-- ── Метаданные ────────────────────────────────────────────────────────────────
id           = "rawkuma"
name         = "Rawkuma"
version      = "1.0.0"
baseUrl      = "https://rawkuma.net"
language     = "ja"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/rawkuma.png"
content_type = "manga"
-- Обложки лежат на rawkuma.net/wp-content/uploads и отдаются только с
-- same-site Referer (иначе CF / hotlink-защита → 403). Картинки глав — на
-- cdn.rawkuma.com, Referer им не нужен.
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

-- string_trim обязателен: кнопка «первая глава» на странице книги имеет
-- href с ведущим пробелом (баг шаблона сайта), иначе URL не абсолютный.
local function absUrl(href)
    return LIB("urls").absUrl(baseUrl, string_trim(href or ""))
end

local url_encode = function(s) return LIB("catalog").urlEncode(s) end

-- Серия — это только /manga/<slug>/. Ссылки на главы (/manga/<slug>/chapter-...)
-- и служебные ссылки отсекаются, иначе каталог засоряется.
local function seriesUrl(href)
    local u = absUrl(href)
    local slug = string.match(u, "^https?://[^/]+/manga/([^/?#]+)/?$")
    if not slug then return nil end
    return baseUrl .. "/manga/" .. slug
end

-- Кэш страницы книги (движок зовёт detail-функции параллельно).
-- getChapterListHash его НЕ использует — ему нужен свежий ответ.
local function fetchPage(url)
    return LIB("fetch").page(url)
end

-- ── JSON-LD (schema.org ComicSeries) ──────────────────────────────────────────
-- Основной источник метаданных книги: <script type="application/ld+json">
-- с "@type": ["Book","ComicSeries"]. Внутри name/description/image/author/
-- genre/creativeWorkStatus/aggregateRating/dateModified. Проверено 2026-11-28.
local function ldSeries(body)
    for block in string.gmatch(body, '<script type="application/ld%+json"[^>]*>(.-)</script>') do
        local ok, d = pcall(json_parse, block)
        if ok and type(d) == "table" then
            local t = d["@type"]
            local isComic = (t == "ComicSeries")
                or (type(t) == "table" and (t[1] == "ComicSeries" or t[2] == "ComicSeries"))
            if isComic then return d end
        end
    end
    return nil
end

-- ── Каталог: admin-ajax advanced_search ───────────────────────────────────────
-- Проверено 2026-11-28: POST /wp-admin/admin-ajax.php?action=advanced_search,
-- тело form-encoded "page=N" — nonce НЕ требуется; обязателен Referer /library/,
-- без него CF отдаёт 403. Страница за концом → "No results found" (0 карточек).
local AJAX = "/wp-admin/admin-ajax.php?action=advanced_search"

local function parseCards(body)
    local items, index = {}, {}
    for _, a in ipairs(html_select(body, "a[href*='/manga/']")) do
        local url = seriesUrl(a.href)
        if url then
            local e = index[url]
            if not e then
                e = { title = "", url = url, cover = "" }
                index[url] = e
                table.insert(items, e)
            end
            -- Обложка и заголовок лежат в разных <a> с одним href → склеиваем по url.
            local img = html_select_first(a.html, "img")
            if img and e.cover == "" then
                local src = img.src
                if not src or src == "" then src = img:attr("data-src") end
                if src and src ~= "" then e.cover = absUrl(src) end
            end
            local t = string_clean(a.text or "")
            if t ~= "" then e.title = t end
        end
    end
    local out = {}
    for _, e in ipairs(items) do
        local title = e.title
        if title == "" then title = string.match(e.url, "/manga/([^/]+)") end
        local item = { title = title, url = e.url }
        if e.cover ~= "" then item.cover = e.cover end
        table.insert(out, item)
    end
    return out
end

local function listing(body)
    -- Referer не задаём: движок подставляет свой, а эндпоинт отдаёт 200 и без него.
    local r = http_post(baseUrl .. AJAX, body)
    if not r.success then
        log_error("rawkuma: listing request failed code=" .. tostring(r.code))
        return { items = {}, hasNext = false }
    end
    local items = parseCards(r.body)
    return { items = items, hasNext = #items > 0 }
end

function getCatalogList(index)
    return listing("page=" .. tostring(LIB("catalog").nextIndex(index)))
end

function getCatalogSearch(index, query)
    local q = string_clean(query or "")
    if q == "" then return { items = {}, hasNext = false } end
    return listing("page=" .. tostring(LIB("catalog").nextIndex(index))
        .. "&query=" .. url_encode(q))
end

-- ── Фильтры ───────────────────────────────────────────────────────────────────
-- Таксономия из var searchTerms на /library/ (2026-11-28). Сайт принимает
-- genre/genre_exclude/type/status как JSON-массивы, orderby — строкой.
local GENRES = {
    { "action", "Action" }, { "adaptions", "Adaptions" }, { "adult", "Adult" },
    { "adventure", "Adventure" }, { "animals", "Animals" }, { "comedy", "Comedy" },
    { "crime", "Crime" }, { "drama", "Drama" }, { "ecchi", "Ecchi" },
    { "fantasy", "Fantasy" }, { "game", "Game" }, { "gender-bender", "Gender Bender" },
    { "girls-love", "Girls' Love" }, { "harem", "Harem" }, { "hentai", "Hentai" },
    { "historical", "Historical" }, { "horror", "Horror" }, { "isekai", "isekai" },
    { "josei", "Josei" }, { "lolicon", "Lolicon" }, { "magic", "magic" },
    { "martial-arts", "Martial Arts" }, { "mature", "Mature" }, { "mecha", "Mecha" },
    { "mystery", "Mystery" }, { "oneshot", "Oneshot" }, { "philosophical", "Philosophical" },
    { "police", "Police" }, { "psychological", "Psychological" }, { "romance", "Romance" },
    { "school-life", "School Life" }, { "sci-fi", "Sci-fi" }, { "seinen", "Seinen" },
    { "shotacon", "Shotacon" }, { "shoujo", "Shoujo" }, { "shoujo-ai", "Shoujo Ai" },
    { "shounen", "Shounen" }, { "shounen-ai", "Shounen Ai" }, { "slice-of-life", "Slice of Life" },
    { "smut", "Smut" }, { "sports", "Sports" }, { "supernatural", "Supernatural" },
    { "thriller", "Thriller" }, { "thriller-2", "Thriller" }, { "tragedy", "Tragedy" },
    { "yaoi", "Yaoi" }, { "yuri", "Yuri" },
}
local TYPES = {
    { "manga", "Manga" }, { "manhua", "Manhua" }, { "manhwa", "Manhwa" }, { "novel", "Novel" },
}
local STATUSES = {
    { "cancelled", "Cancelled" }, { "completed", "Completed" }, { "on-hiatus", "On Hiatus" },
    { "ongoing", "Ongoing" }, { "unknown", "Unknown" },
}
local ORDERBY = {
    { "popular", "Popular" }, { "rating", "Rating" }, { "updated", "Updated" },
    { "bookmarked", "Bookmarked" }, { "title", "Title" },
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
          defaultValue = "popular", options = toOptions(ORDERBY) },
    }
end

-- JSON-массив строк для form-полей genre/type/status (сайт ждёт ["a","b"]).
local function jsonArray(t)
    if type(t) ~= "table" or #t == 0 then return nil end
    local parts = {}
    for _, v in ipairs(t) do
        local s = tostring(v):gsub("\\", "\\\\"):gsub('"', '\\"')
        table.insert(parts, '"' .. s .. '"')
    end
    return "[" .. table.concat(parts, ",") .. "]"
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local parts = { "page=" .. tostring(LIB("catalog").nextIndex(index)) }
    local function addArr(key, val)
        local j = jsonArray(val)
        if j then table.insert(parts, key .. "=" .. url_encode(j)) end
    end
    addArr("genre", filters["genre_included"])
    addArr("genre_exclude", filters["genre_excluded"])
    addArr("type", filters["type_included"])
    addArr("status", filters["status_included"])
    local orderby = filters["orderby"]
    if type(orderby) == "string" and orderby ~= "" then
        table.insert(parts, "orderby=" .. url_encode(orderby))
    end
    -- search_filters=true: приложение присылает поисковую строку как {"query"}.
    local q = filters["_query"]
    if type(q) == "table" then q = q[1] end
    if type(q) == "string" and q ~= "" then
        table.insert(parts, "query=" .. url_encode(q))
    end
    return listing(table.concat(parts, "&"))
end

-- ── Детали книги ──────────────────────────────────────────────────────────────

function getBookTitle(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local h1 = html_select_first(body, "h1[itemprop='name']") or html_select_first(body, "h1")
    if h1 then
        local t = string_clean(h1.text)
        if t ~= "" then return t end
    end
    local d = ldSeries(body)
    if d and type(d.name) == "string" then return string_clean(d.name) end
    return nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local d = ldSeries(body)
    if d and type(d.image) == "table" and type(d.image.url) == "string" then
        return absUrl(d.image.url)
    end
    local img = html_select_first(body, "[itemprop='image'] img")
    if img then
        local src = img.src
        if src and src ~= "" then return absUrl(src) end
    end
    return nil
end

function getBookDescription(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local d = ldSeries(body)
    local desc
    if d and type(d.description) == "string" then desc = string_clean(d.description) end
    if not desc or desc == "" then
        local el = html_select_first(body, "[itemprop='description']")
        if el then desc = string_trim(el.text) end
    end
    if not desc or desc == "" then return nil end
    -- Сайт обрезает описание многоточием-сущностью — убираем хвост.
    desc = regex_replace(desc, "\\s*\\[&hellip;\\]\\s*$", "")
    desc = regex_replace(desc, "\\s*\\[…\\]\\s*$", "")
    return desc ~= "" and desc or nil
end

function getBookAuthor(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local d = ldSeries(body)
    if d and type(d.author) == "table" and type(d.author.name) == "string" then
        local a = string_clean(d.author.name)
        if a ~= "" then return a end
    end
    return nil
end

function getBookGenres(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local out, seen = {}, {}
    local function add(g)
        local t = string_clean(tostring(g))
        if t ~= "" and not seen[t] then seen[t] = true; table.insert(out, t) end
    end
    local d = ldSeries(body)
    if d and type(d.genre) == "table" then
        for _, g in ipairs(d.genre) do add(g) end
    end
    if #out == 0 then
        for _, a in ipairs(html_select(body, "a[itemprop='genre']")) do add(a.text) end
    end
    return out
end

function getBookStatus(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local d = ldSeries(body)
    if d and type(d.creativeWorkStatus) == "string" and d.creativeWorkStatus ~= "" then
        return d.creativeWorkStatus
    end
    return nil
end

-- aggregateRating: ratingValue + bestRating (обычно 6.41 / 10) → "Rating: 6.41/10".
-- Приложение пересчитывает к шкале 0-5 по суффиксу "/N".
function getBookRating(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local d = ldSeries(body)
    if d and type(d.aggregateRating) == "table" then
        local v = d.aggregateRating.ratingValue
        if v ~= nil then
            local best = tonumber(d.aggregateRating.bestRating) or 10
            return "Rating: " .. tostring(v) .. "/" .. tostring(best)
        end
    end
    return nil
end

-- dateModified — ISO 8601 → "YYYY-MM-DD".
function getBookLastUpdate(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local d = ldSeries(body)
    if d and type(d.dateModified) == "string" then
        local m = string.match(d.dateModified, "^(%d%d%d%d%-%d%d%-%d%d)")
        if m then return m end
    end
    return nil
end

-- ── Список глав ───────────────────────────────────────────────────────────────
-- Полный список лежит в HTML страницы книги. Порядок в DOM — новые сверху,
-- движку нужны старые → новые: сортируем по номеру главы из URL
-- (chapter-<major>.<minor>.<id> / data-chapter-number="<major>.<minor>").
local function chapterKey(url)
    local seg = string.match(url, "/chapter%-([%d%.]+)/")
    if not seg then return nil end
    local num = string.match(seg, "^(.-)%.%d+$") or seg
    local major, minor = string.match(num, "^(%d+)%.(%d+)$")
    if major then return tonumber(major), tonumber(minor), num end
    local n = tonumber(num)
    if n then return n, 0, num end
    return nil
end

function getChapterList(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local items, seen = {}, {}
    for _, a in ipairs(html_select(body, "a[href*='/chapter-']")) do
        local href = absUrl(a.href)
        if href ~= "" and not seen[href] then
            local major, minor, num = chapterKey(href)
            if num then
                seen[href] = true
                -- Заголовок — <span> внутри ссылки; a.text склеивает ещё и
                -- относительную дату ("Chapter 1.2 1 year ago"), поэтому берём span.
                local titleEl = html_select_first(a.html, "span")
                local title = string_clean(titleEl and titleEl.text or "")
                if title == "" then title = "Chapter " .. num end
                table.insert(items, {
                    title = title, url = href,
                    _maj = major or 0, _min = minor or 0,
                })
            end
        end
    end
    table.sort(items, function(x, y)
        if x._maj ~= y._maj then return x._maj < y._maj end
        return x._min < y._min
    end)
    for _, it in ipairs(items) do it._maj = nil; it._min = nil end
    return items
end

-- Прямой http_get (не fetchPage): нужен свежий ответ для детекта обновлений.
function getChapterListHash(bookUrl)
    local r = http_get(bookUrl)
    if not r.success then return nil end
    local d = ldSeries(r.body)
    local mod = (d and d.dateModified) or ""
    local count = #html_select(r.body, "a[href*='/chapter-']")
    if mod == "" and count == 0 then return nil end
    return mod .. "|" .. tostring(count)
end

-- ── Страницы главы ────────────────────────────────────────────────────────────
-- Картинки — <img src="https://cdn.rawkuma.com/w/<slug>/<ch>/<n>.jpg">, порядок DOM.
-- Ленивой подгрузки нет (data-src отсутствует), счётчик = числу страниц.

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
        if not src or src == "" then src = img:attr("data-src") end
        if src and src ~= "" then
            local u = absUrl(src)
            if u ~= "" and not seen[u] then
                seen[u] = true
                table.insert(pages, u)
            end
        end
    end
    for _, img in ipairs(html_select(body, "img[src*='cdn.rawkuma.com']")) do add(img) end
    if #pages == 0 then
        for _, img in ipairs(html_select(body, "section[data-image-data] img")) do add(img) end
    end
    if #pages == 0 then
        log_error("rawkuma: no page images found for " .. tostring(url))
    end
    return pages
end

-- Легаси-фолбэк для сборок приложения без поддержки getPageList.
function getChapterText(html, url)
    local body = html
    if not body or body == "" then
        local r = http_get(url)
        if not r.success then return "" end
        body = r.body
    end
    local out = {}
    local pages, seen = {}, {}
    for _, img in ipairs(html_select(body, "img[src*='cdn.rawkuma.com']")) do
        local src = img.src
        if src and src ~= "" and not seen[src] then
            seen[src] = true
            -- & → &amp;: jsoup декодирует атрибут при разборе <img>
            table.insert(out, '<img src="' .. src:gsub("&", "&amp;") .. '">')
        end
    end
    return table.concat(out, "\n")
end
