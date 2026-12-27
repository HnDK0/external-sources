-- ── Метаданные ────────────────────────────────────────────────────────────────
id           = "rawkuma"
name         = "Rawkuma"
version      = "1.0.1"
baseUrl      = "https://rawkuma.net"
language     = "ja"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/rawkuma.png"
content_type = "manga"
-- Обложки лежат на cdn.rawkuma.com/cover/... и отдаются с любым Referer;
-- Referer на сайт оставлен на случай hotlink-защиты. Картинки глав — тоже
-- на cdn.rawkuma.com, без проверки Referer.
referer      = "https://rawkuma.net/"

-- ── Хелперы ───────────────────────────────────────────────────────────────────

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
    return LIB("urls").absUrl(baseUrl, string_trim(href or ""))
end

local url_encode = function(s) return LIB("catalog").urlEncode(s) end

-- Nuxt-переезд 2026-12: сайт отдаёт JSON API /api/v1/*; старые
-- WP-эндпоинты (admin-ajax и HTML-страницы) больше не работают.
local API = baseUrl .. "/api/v1"

-- Кэш деталей книги (движок зовёт detail-функции параллельно).
-- getChapterListHash его НЕ использует — ему нужен свежий ответ.
local function fetchPage(url)
    return LIB("fetch").page(url)
end

local function apiJson(url)
    local r = http_get(url)
    if not r.success then
        log_error("rawkuma: GET " .. url .. " failed code=" .. tostring(r.code))
        return nil
    end
    local ok, body = pcall(json_parse, r.body)
    if not ok or type(body) ~= "table" then
        log_error("rawkuma: bad json for " .. url .. ": " .. string.sub(tostring(r.body), 1, 200))
        return nil
    end
    if body.error then
        log_error("rawkuma: api error for " .. url .. ": " .. tostring(body.message))
        return nil
    end
    return body
end

-- Ссылка на книгу — /series/<slug>; старые сохранённые книги могли быть
-- /manga/<slug> — принимаем оба варианта.
-- Возвращает слаг как в URL (для сборки ссылок) и его percent-форму для API.
local function parseBookUrl(bookUrl)
    local s = tostring(bookUrl or "")
    local slug = string.match(s, "/series/([^/?#]+)") or string.match(s, "/manga/([^/?#]+)")
    if not slug or slug == "" then return nil end
    local apiSlug = slug
    if not string.find(apiSlug, "%%") then apiSlug = url_encode(apiSlug) end
    return slug, apiSlug
end

-- LuaJ tostring(1.0) может дать "1.0" → номер главы/ссылка вида chapter/1.0.
local function formatNumber(n)
    local s = tostring(n)
    s = s:gsub("%.0+$", "")
    if s == "" then s = "0" end
    return s
end

-- ── Каталог ───────────────────────────────────────────────────────────────────
-- GET /api/v1/series?page=N&limit=20&sort=...&order=...
-- Ответ: { data: [...], pagination: { total, totalPages, currentPage, limit, ... } }.
-- page 1-based, у движка index 0-based → nextIndex(index).

local function listing(query)
    local body = apiJson(API .. "/series?" .. query)
    if not body then return { items = {}, hasNext = false } end
    local list = type(body.data) == "table" and body.data or {}
    local items = {}
    for _, s in ipairs(list) do
        if type(s) == "table" and type(s.slug) == "string" and s.slug ~= "" then
            local item = {
                title = string_clean(tostring(s.title or s.slug)),
                url = baseUrl .. "/series/" .. s.slug,
            }
            if type(s.coverUrl) == "string" and s.coverUrl ~= "" then
                item.cover = absUrl(s.coverUrl)
            end
            local rating = s.rating
            if rating ~= nil and tonumber(tostring(rating)) ~= nil then
                item.rating = "Rating: " .. tostring(rating) .. "/10"
            end
            table.insert(items, item)
        end
    end
    local hasNext = #items > 0
    local pagination = body.pagination
    if type(pagination) == "table" then
        local cur, total = tonumber(pagination.currentPage), tonumber(pagination.totalPages)
        if cur and total then hasNext = #items > 0 and cur < total end
    end
    return { items = items, hasNext = hasNext }
end

local function baseQuery(index)
    return "page=" .. tostring(LIB("catalog").nextIndex(index))
        .. "&limit=20&sort=updated&order=desc"
end

function getCatalogList(index)
    return listing(baseQuery(index))
end

function getCatalogSearch(index, query)
    local q = string_clean(query or "")
    if q == "" then return { items = {}, hasNext = false } end
    return listing(baseQuery(index) .. "&q=" .. url_encode(q))
end

-- ── Фильтры ───────────────────────────────────────────────────────────────────
-- Таксономия из GET /api/v1/genres (2026-12-27). API принимает ОДНО значение
-- genre/type/status; type=novel и status=cancelled/on-hiatus/unknown → ошибка.
-- orderby маппится на sort+order (значения из сайтового JS).
local GENRES = {
    { "action", "Action" }, { "adaptions", "Adaptions" }, { "adult", "Adult" },
    { "adventure", "Adventure" }, { "animals", "Animals" }, { "comedy", "Comedy" },
    { "crime", "Crime" }, { "demons", "Demons" }, { "drama", "Drama" },
    { "ecchi", "Ecchi" }, { "fantasy", "Fantasy" }, { "game", "Game" },
    { "gender-bender", "Gender Bender" }, { "girls-love", "Girls' Love" },
    { "harem", "Harem" }, { "hentai", "Hentai" }, { "historical", "Historical" },
    { "horror", "Horror" }, { "isekai", "isekai" }, { "josei", "Josei" },
    { "lolicon", "Lolicon" }, { "magic", "magic" }, { "martial-arts", "Martial Arts" },
    { "mature", "Mature" }, { "mecha", "Mecha" }, { "mystery", "Mystery" },
    { "oneshot", "Oneshot" }, { "philosophical", "Philosophical" },
    { "police", "Police" }, { "psychological", "Psychological" },
    { "romance", "Romance" }, { "school-life", "School Life" }, { "sci-fi", "Sci-fi" },
    { "seinen", "Seinen" }, { "shotacon", "Shotacon" }, { "shoujo", "Shoujo" },
    { "shoujo-ai", "Shoujo Ai" }, { "shounen", "Shounen" },
    { "shounen-ai", "Shounen Ai" }, { "slice-of-life", "Slice of Life" },
    { "smut", "Smut" }, { "sports", "Sports" }, { "supernatural", "Supernatural" },
    { "thriller", "Thriller" }, { "tragedy", "Tragedy" }, { "yaoi", "Yaoi" },
    { "yuri", "Yuri" },
}
local TYPES = {
    { "manga", "Manga" }, { "manhua", "Manhua" }, { "manhwa", "Manhwa" },
}
local STATUSES = {
    { "ongoing", "Ongoing" }, { "completed", "Completed" }, { "hiatus", "Hiatus" },
}
local ORDERBY = {
    { "newest", "Newest" }, { "added", "Recently Added" }, { "oldest", "Oldest" },
    { "popular", "Popular" }, { "title", "Title" },
}
local ORDER_PARAMS = {
    newest = { "updated", "desc" },
    added = { "created", "desc" },
    oldest = { "created", "asc" },
    popular = { "views", "desc" },
    title = { "title", "asc" },
}

local function toOptions(list)
    local out = {}
    for _, o in ipairs(list) do table.insert(out, { value = o[1], label = o[2] }) end
    return out
end

-- search_filters: getCatalogFiltered читает _query → поиск и фильтры вместе.
search_filters = true

function getFilterList()
    return {
        { type = "tristate", key = "genre", label = "Genre", options = toOptions(GENRES) },
        { type = "checkbox", key = "type", label = "Type", options = toOptions(TYPES) },
        { type = "checkbox", key = "status", label = "Status", options = toOptions(STATUSES) },
        { type = "select", key = "orderby", label = "Order By",
          defaultValue = "newest", options = toOptions(ORDERBY) },
    }
end

-- API принимает одно значение, поэтому из списка берём первое.
local function firstValue(val)
    if type(val) == "table" then
        for _, v in ipairs(val) do
            local s = tostring(v)
            if s ~= "" then return s end
        end
        return nil
    end
    if type(val) == "string" and val ~= "" then return val end
    return nil
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local parts = { "page=" .. tostring(LIB("catalog").nextIndex(index)), "limit=20" }
    local function add(key, value)
        if value ~= nil and value ~= "" then
            table.insert(parts, key .. "=" .. url_encode(tostring(value)))
        end
    end
    add("genre", firstValue(filters["genre_included"]))
    add("type", firstValue(filters["type_included"]))
    add("status", firstValue(filters["status_included"]))
    local sort, order = "updated", "desc"
    local orderby = firstValue(filters["orderby"])
    if orderby and ORDER_PARAMS[orderby] then
        sort, order = ORDER_PARAMS[orderby][1], ORDER_PARAMS[orderby][2]
    end
    add("sort", sort)
    add("order", order)
    -- search_filters=true: приложение присылает поисковую строку как {"query"}.
    add("q", firstValue(filters["_query"]))
    return listing(table.concat(parts, "&"))
end

-- ── Детали книги ──────────────────────────────────────────────────────────────
-- GET /api/v1/series/<slug> → { data: { title, synopsis, status, type, rating,
-- coverUrl, updatedAt, authors:[{name}], artists:[{name}], genres:[{name}] } }.

local function seriesData(bookUrl)
    local _, slug = parseBookUrl(bookUrl)
    if not slug then return nil end
    local body = fetchPage(API .. "/series/" .. slug)
    if not body then return nil end
    local ok, decoded = pcall(json_parse, body)
    if not ok or type(decoded) ~= "table" or type(decoded.data) ~= "table" then
        log_error("rawkuma: unexpected series response for " .. tostring(bookUrl))
        return nil
    end
    return decoded.data
end

function getBookTitle(bookUrl)
    local d = seriesData(bookUrl)
    if not d or type(d.title) ~= "string" then return nil end
    local t = string_clean(d.title)
    return t ~= "" and t or nil
end

function getBookCoverImageUrl(bookUrl)
    local d = seriesData(bookUrl)
    if not d or type(d.coverUrl) ~= "string" or d.coverUrl == "" then return nil end
    return absUrl(d.coverUrl)
end

function getBookDescription(bookUrl)
    local d = seriesData(bookUrl)
    if not d or type(d.synopsis) ~= "string" then return nil end
    local desc = string_trim(html_text(d.synopsis))
    return desc ~= "" and desc or nil
end

local function joinNames(list)
    if type(list) ~= "table" then return nil end
    local names = {}
    for _, a in ipairs(list) do
        local n = type(a) == "table" and tostring(a.name or "") or tostring(a)
        n = string_clean(n)
        if n ~= "" then table.insert(names, n) end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

function getBookAuthor(bookUrl)
    local d = seriesData(bookUrl)
    if not d then return nil end
    return joinNames(d.authors)
end

function getBookGenres(bookUrl)
    local d = seriesData(bookUrl)
    if not d or type(d.genres) ~= "table" then return {} end
    local out, seen = {}, {}
    for _, g in ipairs(d.genres) do
        local n = type(g) == "table" and tostring(g.name or "") or tostring(g)
        n = string_clean(n)
        if n ~= "" and not seen[n] then seen[n] = true; table.insert(out, n) end
    end
    return out
end

function getBookStatus(bookUrl)
    local d = seriesData(bookUrl)
    if not d or type(d.status) ~= "string" or d.status == "" then return nil end
    return string_clean(d.status)
end

-- rating приходит строкой по шкале 10 ("7.36") → "Rating: 7.36/10";
-- приложение само пересчитает к 0-5 по суффиксу "/N".
function getBookRating(bookUrl)
    local d = seriesData(bookUrl)
    if not d or d.rating == nil then return nil end
    local s = string_clean(tostring(d.rating))
    if tonumber(s) == nil then return nil end
    return "Rating: " .. s .. "/10"
end

-- updatedAt — ISO 8601 ("2026-12-27T05:49:27.492Z") → "YYYY-MM-DD".
function getBookLastUpdate(bookUrl)
    local d = seriesData(bookUrl)
    if not d or type(d.updatedAt) ~= "string" then return nil end
    return string.match(d.updatedAt, "^(%d%d%d%d%-%d%d%-%d%d)")
end

-- ── Список глав ───────────────────────────────────────────────────────────────
-- GET /api/v1/series/<slug>/chapters?view=index → data:[{id, number, title,
-- publishedAt, ...}], новые сверху. Движку нужны старые → новые: сортируем
-- по числовому number. URL главы: /series/<slug>/chapter/<number>.

function getChapterList(bookUrl)
    local slug, apiSlug = parseBookUrl(bookUrl)
    if not slug then return {} end
    local body = fetchPage(API .. "/series/" .. apiSlug .. "/chapters?view=index")
    if not body then return {} end
    local ok, decoded = pcall(json_parse, body)
    if not ok or type(decoded) ~= "table" or type(decoded.data) ~= "table" then
        log_error("rawkuma: unexpected chapters response for " .. tostring(bookUrl))
        return {}
    end
    local items = {}
    for _, ch in ipairs(decoded.data) do
        local num = type(ch) == "table" and tonumber(ch.number) or nil
        if num then
            local numStr = formatNumber(num)
            table.insert(items, {
                title = "Chapter " .. numStr,
                url = baseUrl .. "/series/" .. slug .. "/chapter/" .. numStr,
                _num = num,
            })
        end
    end
    table.sort(items, function(a, b) return a._num < b._num end)
    for _, it in ipairs(items) do it._num = nil end
    return items
end

-- Прямой http_get (не кэш): нужен свежий ответ для детекта обновлений.
function getChapterListHash(bookUrl)
    local _, slug = parseBookUrl(bookUrl)
    if not slug then return nil end
    local r = http_get(API .. "/series/" .. slug)
    if not r.success then return nil end
    local ok, decoded = pcall(json_parse, r.body)
    if not ok or type(decoded) ~= "table" or type(decoded.data) ~= "table" then return nil end
    local updated = decoded.data.updatedAt
    if type(updated) ~= "string" or updated == "" then return nil end
    return updated
end

-- ── Страницы главы ────────────────────────────────────────────────────────────
-- GET /api/v1/series/<slug>/chapters/<number> →
-- { data: { images:[{ imageIndex, url }] } }. URL картинок уже абсолютные
-- (cdn.rawkuma.com), отдаём как есть, порядок — по imageIndex.

function getPageList(html, url)
    local _, slug = parseBookUrl(url)
    local number = string.match(tostring(url or ""), "/chapter/([^/?#]+)")
    if not slug or not number then
        log_error("rawkuma: unexpected chapter URL " .. tostring(url))
        return {}
    end
    local body = fetchPage(API .. "/series/" .. slug .. "/chapters/" .. number)
    if not body then return {} end
    local ok, decoded = pcall(json_parse, body)
    local data = ok and type(decoded) == "table" and decoded.data or nil
    if type(data) ~= "table" or type(data.images) ~= "table" then
        log_error("rawkuma: unexpected chapter response for " .. tostring(url))
        return {}
    end
    local images = {}
    for i, img in ipairs(data.images) do
        if type(img) == "table" and type(img.url) == "string" and img.url ~= "" then
            table.insert(images, {
                index = tonumber(img.imageIndex) or i,
                url = absUrl(img.url),
            })
        end
    end
    table.sort(images, function(a, b) return a.index < b.index end)
    local pages, seen = {}, {}
    for _, img in ipairs(images) do
        if img.url ~= "" and not seen[img.url] then
            seen[img.url] = true
            table.insert(pages, img.url)
        end
    end
    if #pages == 0 then
        log_error("rawkuma: no page images in chapter API for " .. tostring(url))
    end
    return pages
end

-- Легаси-фолбэк для сборок приложения без поддержки getPageList.
function getChapterText(html, url)
    local out = {}
    for _, src in ipairs(getPageList(html, url)) do
        -- & → &amp;: jsoup декодирует атрибут при разборе <img>
        table.insert(out, '<img src="' .. src:gsub("&", "&amp;") .. '">')
    end
    return table.concat(out, "\n")
end
