-- NontonAnime.id (nontonanime.id) — видео-плагин для NoveLA (content_type = "video")
-- Laravel-сайт. Каталог — /search?page=N (та же страница, что поиск и фильтры),
-- поиск — /search?q=...&page=N, фильтры — /search?year=&status=&type=&genre=.
-- Главная отдаёт AJAX-плитки /ajax/animes?tab=terbaru|populer|top-rated&page=N
-- (JSON {html}), тренды — /trending?season=&year=&page=N.
-- Книга — /anime/<slug>, эпизоды — /<slug>-episode-<N>, все данные эпизодов лежат
-- в `const allEpisodes = [...]` на странице (даже на заблокированной).
-- Поток — /stream/v2/<base64> → HTML с rawUrl; фоллбэк — base64 самого сегмента.
-- Прочие источники сайта (все 3 слота): yoreplayer→blogger, yoredesu
-- (вкл. blogspot), desustream (+embed-фолбэк), abyssplayer (skip, SW-чанки),
-- odvidhide/vidhigh, filedon, playernontonku, uqload, mega, pixeldrain,
-- drive.google/blogspot gdrive, playmogo/dood/dsvplay, megaplay,
-- embedseek/rpmvip, bunny mediadelivery (+embed-фолбэк).
-- Заблокированные эпизоды (required_role) отдают поток без сессии; если вдруг
-- нет, показываем .lock-title/.lock-subtitle сайта.
--
-- Разведка и проверка — 2026-12-28 (фикстуры в отчёте задачи).

id           = "nontonanime_id"
name         = "NontonAnime.id"
version      = "1.0.0"
baseUrl      = "https://nontonanime.id/"
local SITE   = "https://nontonanime.id"
language     = "id"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/nontonanime_id.png"

local BATCH_TIMEOUT = 10000
local _vidhighRefreshReported = {}

-- ============ Guard: engine-API + общие либы (новые сборки NoveLA) ============
local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(name)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, name)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local URLS = tryLib("urls")
local BLOGGER = tryLib("blogger")
local YOREDESU = tryLib("yoredesu")
local DESUSTREAM = tryLib("desustream")
local ABYSS = tryLib("abyssplayer")
local VIDHIGH = tryLib("vidhigh")
local FILEDON = tryLib("filedon")
local PLAYERNONTONKU = tryLib("playernontonku")
local UQLOAD = tryLib("uqload")
local MEGA = tryLib("mega")
local PIXELDRAIN = tryLib("pixeldrain")
local DOOD = tryLib("dood")
local MEGAPLAY = tryLib("megaplay")
local MEDIADELIVERY = tryLib("mediadelivery")
local RPMVIP = tryLib("rpmvip")

local function ensureEngine()
    local missing = {}
    -- Движковые API резолверов: base64 (yoreplayer/yoredesu/stream-v2),
    -- бинарь base64 (abyss media), unpack_packed (uqload/desustream/
    -- playernontonku), md5+aes_ctr (abyss), aes_decrypt (vidhigh).
    for _, name in ipairs({
        "base64_decode", "base64_decode_bytes", "unpack_packed",
        "md5", "aes_ctr", "aes_decrypt",
    }) do
        if rawget(_G, name) == nil then missing[#missing + 1] = name end
    end
    if #missing > 0 then
        show_error("NoveLA update required",
            "This plugin needs new functions (" .. table.concat(missing, ", ") ..
            "). Update the app to the latest version.")
        error("A newer version of the app is required: " .. table.concat(missing, ","), 0)
    end
    if not HAS_LIBS then
        show_error("NoveLA update required",
            "This plugin needs shared libraries (require_lib). Update the app to the latest version.")
        error("A newer version of the app is required: require_lib", 0)
    end
    if not URLS or not BLOGGER or not YOREDESU or not DESUSTREAM or not ABYSS
        or not VIDHIGH or not FILEDON or not PLAYERNONTONKU or not UQLOAD
        or not MEGA or not PIXELDRAIN or not DOOD or not MEGAPLAY
        or not MEDIADELIVERY or not RPMVIP then
        show_error("Libraries not loaded",
            "Open the extensions screen and tap update, then restart the app. " .. (libErr or ""))
        error("Shared libraries not loaded", 0)
    end
end

local function absUrl(href)
    return URLS.absUrl(baseUrl, href)
end

-- ============ Страница книги (один http_get на весь вызов движка) ============

local _pageCache = {}

local function fetchPage(url)
    local cached = _pageCache[url]
    if cached ~= nil then return cached end
    local r = http_get(url, { timeout = 15000 })
    if not r.success then
        log_error("NontonAnime.id: page request failed (HTTP " .. tostring(r.code) .. ") " .. url)
        return nil
    end
    _pageCache[url] = r.body
    return r.body
end

-- ============ JSON-помощники ============

-- Сбалансированный фрагмент JSON начиная с позиции openPos (учёт строк/эскейпов).
local function balancedAt(s, openPos)
    if type(s) ~= "string" or type(openPos) ~= "number" then return nil end
    local open = s:sub(openPos, openPos)
    if open ~= "{" and open ~= "[" then return nil end
    local close = open == "{" and "}" or "]"
    local depth, inStr, esc = 0, false, false
    for i = openPos, #s do
        local c = s:sub(i, i)
        if inStr then
            if esc then esc = false
            elseif c == "\\" then esc = true
            elseif c == '"' then inStr = false end
        else
            if c == '"' then inStr = true
            elseif c == open then depth = depth + 1
            elseif c == close then
                depth = depth - 1
                if depth == 0 then return s:sub(openPos, i) end
            end
        end
    end
    return nil
end

local function jsonAfterMarker(s, marker, openChar)
    if type(s) ~= "string" then return nil end
    local p = string.find(s, marker, 1, true)
    if not p then return nil end
    local q = string.find(s, openChar, p + #marker, true)
    if not q then return nil end
    return balancedAt(s, q)
end

local function parseJsonAfterMarker(s, marker, openChar)
    local raw = jsonAfterMarker(s, marker, openChar)
    if not raw then return nil end
    local ok, obj = pcall(json_parse, raw)
    if not ok or type(obj) ~= "table" then return nil end
    return obj
end

local function allEpisodes(body)
    return parseJsonAfterMarker(body, "const allEpisodes", "[")
end

local function datePrefix(str)
    if type(str) ~= "string" then return nil end
    return str:match("(%d%d%d%d%-%d%d%-%d%d)")
end

-- ============ Карточки каталога ============

-- /search: <a class="anime-card" href="...">, img.anime-poster, .anime-title.
local function collectSearchBooks(body)
    local items = {}
    if type(body) ~= "string" then return items end
    for _, card in ipairs(html_select(body, "a.anime-card")) do
        local href = card.href
        if type(href) ~= "string" or href == "" then href = card:attr("href") end
        local titleEl = html_select_first(card.html, ".anime-title")
        local title = nil
        if titleEl then
            if type(titleEl.title) == "string" and titleEl.title ~= "" then
                title = titleEl.title
            else
                title = html_text(titleEl.html)
            end
        end
        title = title and string_clean(title) or ""
        if type(href) == "string" and href ~= "" and title ~= "" then
            local book = { title = title, url = absUrl(href) }
            local img = html_select_first(card.html, "img.anime-poster")
            if img and type(img.src) == "string" and img.src ~= "" then
                book.cover = absUrl(img.src)
            end
            items[#items + 1] = book
        end
    end
    return items
end

local function searchHasNext(body)
    if type(body) ~= "string" then return false end
    local nxt = body:match('nextUrl%s*=%s*"([^"]*)"')
    return nxt ~= nil and nxt ~= ""
end

-- /ajax/animes: a.anime-card-v1, img.anime-card-poster-v1, .anime-card-title-v1,
-- рейтинг в JSON атрибута @mouseenter (rating:&quot;6.7&quot; → "6.7/10").
local function collectAjaxBooks(html)
    local items = {}
    if type(html) ~= "string" then return items end
    for _, card in ipairs(html_select(html, "a.anime-card-v1")) do
        local href = card.href
        if type(href) ~= "string" or href == "" then href = card:attr("href") end
        local titleEl = html_select_first(card.html, ".anime-card-title-v1")
        local title = titleEl and string_clean(html_text(titleEl.html)) or ""
        if type(href) == "string" and href ~= "" and title ~= "" then
            local book = { title = title, url = absUrl(href) }
            local img = html_select_first(card.html, ".anime-card-poster-v1")
            if img and type(img.src) == "string" and img.src ~= "" then
                book.cover = absUrl(img.src)
            end
            local rating = card.html:match("rating&quot;:%s*&quot;([%d%.]+)&quot;")
                or card.html:match('rating":%s*"([%d%.]+)"')
            if rating then book.rating = rating .. "/10" end
            items[#items + 1] = book
        end
    end
    return items
end

-- /trending: a.trending-styled-card-wrapper, .trending-core-img, .trending-anime-title.
local function collectTrendingBooks(body)
    local items = {}
    if type(body) ~= "string" then return items end
    for _, card in ipairs(html_select(body, "a.trending-styled-card-wrapper")) do
        local href = card.href
        if type(href) ~= "string" or href == "" then href = card:attr("href") end
        local titleEl = html_select_first(card.html, ".trending-anime-title")
        local title = titleEl and string_clean(html_text(titleEl.html)) or ""
        if type(href) == "string" and href ~= "" and title ~= "" then
            local book = { title = title, url = absUrl(href) }
            local img = html_select_first(card.html, ".trending-core-img")
            if img and type(img.src) == "string" and img.src ~= "" then
                book.cover = absUrl(img.src)
            end
            items[#items + 1] = book
        end
    end
    return items
end

local function trendingHasNext(body, page)
    if type(body) ~= "string" then return false end
    local nxt = page + 1
    if body:find("page=" .. nxt .. "\"", 1, true) then return true end
    if body:find("page=" .. nxt .. "&amp;", 1, true) then return true end
    if body:find("page=" .. nxt .. "&", 1, true) then return true end
    return false
end

-- ============ Каталог, поиск, фильтры ============

function getCatalogList(index)
    ensureEngine()
    index = tonumber(index) or 0
    local body = fetchPage(SITE .. "/search?page=" .. (index + 1))
    if not body then return { items = {}, hasNext = false } end
    return { items = collectSearchBooks(body), hasNext = searchHasNext(body) }
end

function getCatalogSearch(index, query)
    ensureEngine()
    index = tonumber(index) or 0
    if type(query) ~= "string" or query == "" then
        return { items = {}, hasNext = false }
    end
    local url = SITE .. "/search?q=" .. url_encode(query) .. "&page=" .. (index + 1)
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = collectSearchBooks(body), hasNext = searchHasNext(body) }
end

-- Опции select на /search — из onclick="selectOption('genre', 'value', 'Label'[, ...])".
local function parseSelectOptions(body, key)
    local out, seen = {}, {}
    if type(body) ~= "string" then return out end
    local pat = "selectOption%('" .. key .. "', '([^']*)', '([^']*)'[^%)]*%)"
    for value, label in body:gmatch(pat) do
        if not seen[value] then
            seen[value] = true
            out[#out + 1] = { value = value, label = label }
        end
    end
    return out
end

function getFilterList()
    ensureEngine()
    local body = fetchPage(SITE .. "/search") or ""
    return {
        {
            type         = "select",
            key          = "sort",
            label        = "Sort",
            defaultValue = "terbaru",
            options      = {
                { value = "terbaru",   label = "Terbaru" },
                { value = "populer",   label = "Populer" },
                { value = "top-rated", label = "Top Rated" },
                { value = "trending",  label = "Trending" },
            },
        },
        {
            type         = "select",
            key          = "season",
            label        = "Season (Trending)",
            defaultValue = "",
            options      = {
                { value = "",       label = "All Seasons" },
                { value = "Spring", label = "Spring" },
                { value = "Summer", label = "Summer" },
                { value = "Fall",   label = "Fall" },
                { value = "Winter", label = "Winter" },
            },
        },
        {
            type         = "text",
            key          = "q",
            label        = "Search",
            defaultValue = "",
        },
        {
            type         = "select",
            key          = "year",
            label        = "Year",
            defaultValue = "",
            options      = parseSelectOptions(body, "year"),
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options      = parseSelectOptions(body, "status"),
        },
        {
            type         = "select",
            key          = "type",
            label        = "Type",
            defaultValue = "",
            options      = parseSelectOptions(body, "type"),
        },
        {
            type         = "select",
            key          = "genre",
            label        = "Genre",
            defaultValue = "",
            options      = parseSelectOptions(body, "genre"),
        },
    }
end

function getCatalogFiltered(index, filters)
    ensureEngine()
    index = tonumber(index) or 0
    filters = filters or {}
    local page = index + 1
    local sort   = filters.sort   or "terbaru"
    local season = filters.season or ""
    local q      = filters.q      or ""
    local year   = filters.year   or ""
    local status = filters.status or ""
    local type_  = filters.type   or ""
    local genre  = filters.genre  or ""

    -- Тренды: отдельная страница с сезоном/годом.
    if sort == "trending" then
        local url = SITE .. "/trending?page=" .. page
        if season ~= "" then url = url .. "&season=" .. url_encode(season) end
        if year ~= "" then url = url .. "&year=" .. url_encode(year) end
        local body = fetchPage(url)
        if not body then return { items = {}, hasNext = false } end
        return { items = collectTrendingBooks(body), hasNext = trendingHasNext(body, page) }
    end

    -- Плитки главной (/ajax) — только без остальных фильтров.
    if (sort == "terbaru" or sort == "populer" or sort == "top-rated")
        and q == "" and year == "" and status == "" and type_ == "" and genre == "" then
        local url = SITE .. "/ajax/animes?tab=" .. url_encode(sort) .. "&page=" .. page
        local r = http_get(url, { timeout = 15000 })
        if not r.success then
            log_error("NontonAnime.id: ajax request failed (HTTP " .. tostring(r.code) .. ") " .. url)
            return { items = {}, hasNext = false }
        end
        local data = json_parse(r.body)
        local html = type(data) == "table" and data.html or ""
        local items = collectAjaxBooks(html)
        return { items = items, hasNext = #items > 0 }
    end

    -- /search не умеет сортировку — при прочих фильтрах sort игнорируется.
    local params = {}
    if q ~= "" then params[#params + 1] = "q=" .. url_encode(q) end
    if year ~= "" then params[#params + 1] = "year=" .. url_encode(year) end
    if status ~= "" then params[#params + 1] = "status=" .. url_encode(status) end
    if type_ ~= "" then params[#params + 1] = "type=" .. url_encode(type_) end
    if genre ~= "" then params[#params + 1] = "genre=" .. url_encode(genre) end
    params[#params + 1] = "page=" .. page
    local body = fetchPage(SITE .. "/search?" .. table.concat(params, "&"))
    if not body then return { items = {}, hasNext = false } end
    return { items = collectSearchBooks(body), hasNext = searchHasNext(body) }
end

-- ============ Страница книги ============

local function metaValue(body, label)
    if type(body) ~= "string" then return nil end
    for _, item in ipairs(html_select(body, ".meta-item")) do
        local strong = html_select_first(item.html, "strong")
        local key = strong and string_clean(html_text(strong.html)) or ""
        if key == label then
            local span = html_select_first(item.html, "span")
            if span then
                local value = string_clean(html_text(span.html))
                if value ~= "" then return value end
            end
        end
    end
    return nil
end

function getBookTitle(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".hero-title")
    if not el then return nil end
    local text = string_clean(html_text(el.html))
    return text ~= "" and text or nil
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local img = html_select_first(body, ".hero-poster img")
    if not img or type(img.src) ~= "string" or img.src == "" then return nil end
    local cover = absUrl(img.src)
    return cover ~= "" and cover or nil
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".hero-description")
    if not el then el = html_select_first(body, ".hero-short-description") end
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    return text ~= "" and text or nil
end

function getBookStatus(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    return metaValue(body, "Status")
end

function getBookRating(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local value = metaValue(body, "Rating")
    if not value or not tonumber(value) then return nil end
    return value .. "/10"
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local value = metaValue(body, "Genres")
    if not value then return {} end
    local genres, seen = {}, {}
    for part in value:gmatch("[^,]+") do
        local g = string_clean(part)
        if g ~= "" and not seen[g] then
            seen[g] = true
            genres[#genres + 1] = g
        end
    end
    return genres
end

function getBookLastUpdate(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local episodes = allEpisodes(body)
    if not episodes then return nil end
    local latest = nil
    for _, ep in ipairs(episodes) do
        local d = datePrefix(ep.updated_at)
        if d and (not latest or d > latest) then latest = d end
    end
    return latest
end

function getChapterList(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local episodes = allEpisodes(body)
    if not episodes then return {} end
    local slug = bookUrl:match("/anime/([^/?#]+)") or bookUrl:match("([^/?#]+)/?$")
    if not slug or slug == "" then return {} end
    local rows = {}
    for _, ep in ipairs(episodes) do
        local num = tonumber(ep.episode_number)
        if num then
            rows[#rows + 1] = {
                num      = num,
                title    = "Episode " .. tostring(num),
                url      = SITE .. "/" .. slug .. "-episode-" .. tostring(num),
                uploaded = datePrefix(ep.air_date),
            }
        end
    end
    table.sort(rows, function(a, b) return a.num < b.num end)
    local chapters = {}
    for _, row in ipairs(rows) do
        chapters[#chapters + 1] = {
            title    = row.title,
            url      = row.url,
            uploaded = row.uploaded,
        }
    end
    return chapters
end

-- ============ Потоки эпизода ============

local function resolveStream(body, streamUrl)
    if type(body) == "string" and body ~= "" then
        local raw = body:match('rawUrl%s*=%s*"([^"]+)"')
        if raw and raw ~= "" then
            raw = URLS.unescapeSlashes(raw)
            if raw:find("^https?://") then return raw end
        end
    end
    -- Фоллбэк: последний сегмент /stream/v2/<base64> — сам прямой URL.
    local seg = streamUrl:match("/stream/v2/([^/?#]+)")
    if seg and seg ~= "" then
        local decoded = base64_decode(seg)
        if type(decoded) == "string" and decoded ~= "" then
            decoded = URLS.unescapeSlashes(decoded)
            if decoded:find("^https?://") then return decoded end
        end
    end
    return nil
end

local function normalizeSourceUrl(raw)
    if type(raw) ~= "string" then return "" end
    local url = string_trim(raw)
    if url == "" then return "" end
    if url:sub(1, 2) == "//" then return "https:" .. url end
    if url:sub(1, 1) == "/" then return SITE .. url end
    if url:find("^https?://") then return url end
    return SITE .. "/" .. url:gsub("^/+", "")
end

local function isMegaHost(host)
    return host == "mega.nz" or host == "mega.co.nz"
        or host:sub(-8) == ".mega.nz" or host:sub(-11) == ".mega.co.nz"
end

local function percentDecode(s)
    if type(s) ~= "string" then return s end
    return (s:gsub("%%(%x%x)", function(h)
        return string.char(tonumber(h, 16))
    end))
end

local function queryParam(url, key)
    local v = url:match("[?&]" .. key .. "=([^&#]+)")
    if v then return percentDecode(v) end
    return nil
end

local function isDriveHost(host)
    return host == "drive.google.com" or host == "drive.usercontent.google.com"
        or host:sub(-17) == ".drive.google.com"
end

local function classifySource(url)
    local low = url:lower()
    local host = URLS.hostOf(url)
    if low:find("/stream/v2/", 1, true) then return "stream" end
    if low:find("yoreplayer", 1, true) then return "yoreplayer" end
    if isDriveHost(host) then return "drive" end
    if low:find("yoredesu.blogspot", 1, true) then return "yoredesu" end
    if host:sub(-13) == ".blogspot.com" or host == "blogspot.com" then
        local provider = (queryParam(url, "provider") or ""):lower()
        if provider == "gdrive" then return "blogspot_gdrive" end
        if queryParam(url, "link") then return "yoredesu" end
    end
    if low:find("desustream", 1, true) then return "desustream" end
    if low:find("abyssplayer", 1, true) then return "abyss" end
    if low:find("odvidhide", 1, true) or host:find("vidhigh", 1, true) then
        return "vidhigh"
    end
    if low:find("filedon", 1, true) then return "filedon" end
    if low:find("playernontonku", 1, true) then return "playernontonku" end
    if host:find("playmogo", 1, true) or host:find("dood", 1, true)
        or host:find("dsvplay", 1, true) then
        return "dood"
    end
    if low:find("megaplay", 1, true) then return "megaplay" end
    if host:find("embedseek", 1, true) or host:find("rpmvip", 1, true) then
        return "rpmvip"
    end
    if host:find("mediadelivery", 1, true) then return "mediadelivery" end
    if low:find("uqload", 1, true) then return "uqload" end
    if isMegaHost(host) then return "mega" end
    if host:find("pixeldrain", 1, true) then return "pixeldrain" end
    if low:find("blogger.com/video.g", 1, true) then return "blogger" end
    local path = low:match("^[^?#]+") or low
    if path:find("%.m3u8$") or path:find("%.mp4$") then return "direct" end
    return "unknown"
end

local function headerFirst(headers, name)
    if type(headers) ~= "table" then return nil end
    local target = name:lower()
    local v = headers[name] or headers[target]
    if v == nil then
        for k, val in pairs(headers) do
            if type(k) == "string" and k:lower() == target then
                v = val
                break
            end
        end
    end
    if type(v) == "table" then return v[1] end
    if type(v) == "string" then return v end
    return nil
end

local function addJobSource(job, url, variant, mime, headers, exactQuality)
    if type(url) ~= "string" or url == "" then return end
    url = URLS.unescapeSlashes(url):gsub("&amp;", "&")
    job.sources = job.sources or {}
    for _, existing in ipairs(job.sources) do
        if existing.url == url then return end
    end
    local quality = exactQuality
    if quality == nil then
        quality = job.name or ""
        if type(variant) == "string" and variant ~= "" and variant:upper() ~= "AUTO"
            and variant ~= quality then
            quality = quality ~= "" and (quality .. " · " .. variant) or variant
        end
        if quality == "" then quality = "Stream" end
    end
    local resolvedMime = mime
    if not resolvedMime or resolvedMime == "" then
        local low = url:lower()
        if low:find("%.m3u8") then resolvedMime = "hls" end
    end
    job.sources[#job.sources + 1] = {
        url = url,
        quality = quality,
        mime = resolvedMime,
        headers = headers,
    }
end

function getVideoList(episodeUrl)
    ensureEngine()
    local r = http_get(episodeUrl, { timeout = 15000 })
    if not r.success then
        log_error("NontonAnime.id: episode request failed (HTTP " .. tostring(r.code) .. ") " .. tostring(episodeUrl))
        return {}
    end
    local episodes = allEpisodes(r.body)
    if not episodes then
        log_error("NontonAnime.id: allEpisodes not found on " .. tostring(episodeUrl))
        return {}
    end
    local number = tonumber(episodeUrl:match("%-episode%-(%d+)"))
        or tonumber(r.body:match("yore%-episode%-number[^>]*>(%d+)<"))
    local target = nil
    if number then
        for _, ep in ipairs(episodes) do
            if tonumber(ep.episode_number) == number then
                target = ep
                break
            end
        end
    end
    if not target then
        log_error("NontonAnime.id: episode " .. tostring(number) .. " not found in allEpisodes")
        return {}
    end

    local jobs, seenInput = {}, {}
    local fields = {
        { url = target.video_url,  name = target.server1_name },
        { url = target.video_url2, name = target.server2_name },
        { url = target.video_url3, name = target.server3_name },
    }
    for idx, field in ipairs(fields) do
        local url = normalizeSourceUrl(field.url)
        if url ~= "" and not seenInput[url] then
            seenInput[url] = true
            local name = type(field.name) == "string" and string_clean(field.name) or ""
            if name == "" then name = "Server " .. idx end
            jobs[#jobs + 1] = {
                url = url,
                name = name,
                kind = classifySource(url),
            }
        end
    end

    local phase1, phase1Meta = {}, {}
    local function addPhase1(url, action, job, extra)
        local req = { url = url, timeout = BATCH_TIMEOUT }
        if type(extra) == "table" then
            for k, v in pairs(extra) do req[k] = v end
        end
        phase1[#phase1 + 1] = req
        phase1Meta[#phase1Meta + 1] = { action = action, job = job }
    end

    local vidhighMap, vidhighOrder = {}, {}
    local function addVidhighTarget(host, slug, job)
        local key = host .. "|" .. slug
        local target = vidhighMap[key]
        if not target then
            target = { host = host, slug = slug, jobs = {} }
            vidhighMap[key] = target
            vidhighOrder[#vidhighOrder + 1] = target
        end
        for _, existing in ipairs(target.jobs) do
            if existing == job then return end
        end
        target.jobs[#target.jobs + 1] = job
    end

    for _, job in ipairs(jobs) do
        local kind = job.kind
        if kind == "stream" then
            addPhase1(job.url, "stream", job)
        elseif kind == "yoreplayer" or kind == "blogger" then
            local bloggerUrl = job.url
            if kind == "yoreplayer" then
                local targetUrl, err = BLOGGER.videoUrlFromYoreplayer(job.url)
                if not targetUrl then
                    log_error("NontonAnime.id: yoreplayer: " .. tostring(err) .. " — " .. job.url)
                    bloggerUrl = nil
                else
                    bloggerUrl = targetUrl
                end
            end
            if bloggerUrl then
                local token = BLOGGER.extractToken(bloggerUrl)
                if token then
                    job.token = token
                    job.bloggerUrl = bloggerUrl
                    addPhase1(BLOGGER.pageUrl(token), "blogger_page", job)
                else
                    log_error("NontonAnime.id: blogger: no token in " .. bloggerUrl)
                end
            end
        elseif kind == "yoredesu" then
            local list, err = YOREDESU.resolve(job.url)
            if type(list) == "table" and #list > 0 then
                for _, entry in ipairs(list) do
                    addJobSource(job, entry.url, entry.label, entry.mime, nil)
                end
            else
                log_error("NontonAnime.id: yoredesu: " .. tostring(err) .. " — " .. job.url)
            end
        elseif kind == "drive" then
            local direct = URLS.driveDirectUrl(job.url)
            if direct then
                addJobSource(job, direct, nil, "mp4", nil)
            else
                log_error("NontonAnime.id: drive: cannot parse link " .. job.url)
            end
        elseif kind == "blogspot_gdrive" then
            local link = queryParam(job.url, "link")
            if link and link ~= "" then
                local driveLink = link
                if not link:find("^https?://") then
                    driveLink = "https://drive.google.com/file/d/" .. link .. "/view"
                end
                local direct = URLS.driveDirectUrl(driveLink)
                if direct then
                    addJobSource(job, direct, nil, "mp4", nil)
                else
                    log_error("NontonAnime.id: blogspot gdrive: cannot resolve link="
                        .. link .. " — " .. job.url)
                end
            else
                log_error("NontonAnime.id: blogspot gdrive: no link param — " .. job.url)
            end
        elseif kind == "dood" then
            addPhase1(job.url, "dood", job, {
                headers = { ["Referer"] = SITE .. "/" },
            })
        elseif kind == "megaplay" then
            local host, id, typ, err = MEGAPLAY.parseUrl(job.url)
            if host and id and typ then
                job.megaHost = host
                addPhase1(MEGAPLAY.apiUrl(host, id, typ), "megaplay", job, {
                    headers = MEGAPLAY.requestHeaders(job.url),
                })
            else
                log_error("NontonAnime.id: megaplay: " .. tostring(err) .. " — " .. job.url)
            end
        elseif kind == "rpmvip" then
            local host, hash, err = RPMVIP.parseEmbedUrl(job.url)
            if host and hash then
                job.rpmHost = host
                addPhase1(RPMVIP.apiUrl(host, hash), "rpmvip", job, {
                    headers = RPMVIP.requestHeaders(host),
                })
            else
                log_error("NontonAnime.id: rpmvip: " .. tostring(err) .. " — " .. job.url)
            end
        elseif kind == "mediadelivery" then
            addPhase1(job.url, "mediadelivery", job)
        elseif kind == "mega" then
            local megaUrl = MEGA.streamUrl(job.url)
            if megaUrl then
                addJobSource(job, megaUrl, "MEGA", nil, nil)
            else
                log_error("NontonAnime.id: mega: cannot parse link " .. job.url)
            end
        elseif kind == "pixeldrain" then
            local src = PIXELDRAIN.resolve("pdrain", job.url)
            if type(src) == "table" and type(src.url) == "string" and src.url ~= "" then
                addJobSource(job, src.url, nil, src.mime or "mp4", nil)
            else
                log_error("NontonAnime.id: pixeldrain: cannot parse link " .. job.url)
            end
        elseif kind == "direct" then
            addJobSource(job, job.url, nil, nil, nil)
        elseif kind == "vidhigh" then
            local host = URLS.hostOf(job.url)
            local slug = VIDHIGH.slugFromUrl(job.url)
            if VIDHIGH.isVidhighHost(host) and slug then
                addVidhighTarget(host, slug, job)
            elseif slug then
                addPhase1(job.url, "vidhigh_redirect", job, { followRedirects = false })
            else
                log_error("NontonAnime.id: vidhigh: no slug in URL " .. job.url)
            end
        elseif kind == "desustream" then
            addPhase1(job.url, "desustream", job)
        elseif kind == "abyss" then
            addPhase1(job.url, "abyss", job)
        elseif kind == "filedon" then
            addPhase1(job.url, "filedon", job)
        elseif kind == "playernontonku" then
            addPhase1(job.url, "playernontonku", job)
        elseif kind == "uqload" then
            addPhase1(job.url, "uqload", job)
        else
            -- Неизвестный embed: одна проверка редиректа (может вести на vidhigh).
            addPhase1(job.url, "redirect_probe", job, { followRedirects = false })
        end
    end

    local bloggerJobs = {}

    if #phase1 > 0 then
        local responses = http_get_batch(phase1, { timeout = BATCH_TIMEOUT })
        if type(responses) ~= "table" then responses = {} end
        for idx, meta in ipairs(phase1Meta) do
            local action = meta.action
            local job = meta.job
            local res = responses[idx]
            local ok = type(res) == "table" and res.success and type(res.body) == "string"
            if action == "stream" then
                local direct = resolveStream(ok and res.body or nil, job.url)
                if direct then
                    addJobSource(job, direct, nil, nil, { ["Referer"] = SITE .. "/" })
                else
                    log_error("NontonAnime.id: stream: cannot resolve " .. job.url)
                end
            elseif action == "desustream" then
                local added = 0
                if ok then
                    local list = DESUSTREAM.resolve(res.body)
                    for _, entry in ipairs(list or {}) do
                        addJobSource(job, entry.url, entry.label, entry.mime,
                            { ["Referer"] = SITE .. "/" })
                        added = added + 1
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: desustream request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
                if added == 0 then
                    addJobSource(job, job.url, nil, "embed",
                        { ["Referer"] = SITE .. "/" }, "Desustream")
                end
            elseif action == "abyss" then
                if ok then
                    local list, err = ABYSS.resolve(res.body)
                    if type(list) == "table" and #list > 0 then
                        for _, entry in ipairs(list) do
                            addJobSource(job, entry.url, entry.label, entry.mime, nil)
                        end
                    else
                        log_error("NontonAnime.id: skip abyssplayer — " .. tostring(err) .. " — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: skip abyssplayer — request failed (HTTP " .. tostring(code) .. ") — " .. job.url)
                end
            elseif action == "filedon" then
                if ok then
                    local list, err = FILEDON.resolve(res.body)
                    if type(list) == "table" and #list > 0 then
                        for _, entry in ipairs(list) do
                            addJobSource(job, entry.url, entry.label, entry.mime, nil)
                        end
                    else
                        log_error("NontonAnime.id: filedon: " .. tostring(err) .. " — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: filedon request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
            elseif action == "playernontonku" then
                if ok then
                    local list, err = PLAYERNONTONKU.resolve(res.body, job.url)
                    if type(list) == "table" and #list > 0 then
                        local referer = URLS.origin(job.url) or (job.url:match("^(https?://[^/]+)") .. "/")
                        for _, entry in ipairs(list) do
                            addJobSource(job, entry.url, entry.label, entry.mime,
                                { ["Referer"] = referer })
                        end
                    else
                        log_error("NontonAnime.id: playernontonku: " .. tostring(err) .. " — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: playernontonku request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
            elseif action == "uqload" then
                if ok then
                    local urls, err = UQLOAD.resolve(res.body)
                    if type(urls) == "table" and #urls > 0 then
                        for _, u in ipairs(urls) do
                            addJobSource(job, u, nil, nil, { ["Referer"] = job.url })
                        end
                    else
                        log_error("NontonAnime.id: uqload: " .. tostring(err or "no sources") .. " — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: uqload request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
            elseif action == "dood" then
                if ok then
                    local url, mime, referer = DOOD.resolveDood(job.url, res.body)
                    if url then
                        addJobSource(job, url, nil, mime or "mp4",
                            { ["Referer"] = referer or job.url })
                    else
                        log_error("NontonAnime.id: dood: no stream (pass_md5/captcha) — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: dood request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
            elseif action == "megaplay" then
                local host = job.megaHost or URLS.hostOf(job.url)
                if ok then
                    local list, err = MEGAPLAY.resolveJson(res.body, host)
                    if type(list) == "table" and #list > 0 then
                        for _, entry in ipairs(list) do
                            addJobSource(job, entry.url, nil, entry.mime or "hls",
                                entry.headers or { ["Referer"] = "https://" .. host .. "/" })
                        end
                    else
                        log_error("NontonAnime.id: megaplay: " .. tostring(err) .. " — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: megaplay request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
            elseif action == "rpmvip" then
                if ok then
                    local url, err = RPMVIP.resolveJson(res.body)
                    if url then
                        local low = url:lower()
                        local mime = low:find("%.m3u8") and "hls" or "mp4"
                        addJobSource(job, url, nil, mime,
                            { ["Referer"] = "https://" .. (job.rpmHost or URLS.hostOf(job.url)) .. "/" })
                    else
                        log_error("NontonAnime.id: rpmvip: " .. tostring(err) .. " — " .. job.url)
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: rpmvip request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
            elseif action == "mediadelivery" then
                local added = 0
                if ok then
                    local list = MEDIADELIVERY.resolve(res.body, job.url)
                    for _, entry in ipairs(list or {}) do
                        addJobSource(job, entry.url, entry.label, entry.mime,
                            { ["Referer"] = SITE .. "/" })
                        added = added + 1
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: mediadelivery request failed (HTTP " .. tostring(code) .. ") " .. job.url)
                end
                if added == 0 then
                    addJobSource(job, job.url, nil, "embed",
                        { ["Referer"] = SITE .. "/" }, (job.name or "Stream") .. " · embed")
                end
            elseif action == "vidhigh_redirect" or action == "redirect_probe" then
                local location = type(res) == "table" and headerFirst(res.headers, "location") or nil
                if type(location) == "string" and location ~= "" then
                    local finalUrl = location
                    if not finalUrl:find("^https?://") then
                        finalUrl = URLS.resolve(finalUrl, job.url)
                    end
                    local host = URLS.hostOf(finalUrl)
                    local slug = VIDHIGH.slugFromUrl(finalUrl)
                    if host and slug and VIDHIGH.isVidhighHost(host) then
                        addVidhighTarget(host, slug, job)
                    else
                        log_error("NontonAnime.id: skip unsupported source " .. job.url
                            .. " (redirect -> " .. tostring(location) .. ")")
                    end
                else
                    local prefix = action == "vidhigh_redirect" and "vidhigh: no redirect to vidhigh host"
                        or "skip unsupported source"
                    log_error("NontonAnime.id: " .. prefix .. " " .. job.url)
                end
            elseif action == "blogger_page" then
                if ok then
                    local sid, bl, err = BLOGGER.parsePage(res.body)
                    if sid and bl then
                        job.sid = sid
                        job.bl = bl
                        bloggerJobs[#bloggerJobs + 1] = job
                    else
                        log_error("NontonAnime.id: blogger: " .. tostring(err) .. " — "
                            .. (job.bloggerUrl or job.url))
                    end
                else
                    local code = type(res) == "table" and res.code or "?"
                    log_error("NontonAnime.id: blogger page request failed (HTTP " .. tostring(code) .. ") — "
                        .. (job.bloggerUrl or job.url))
                end
            end
        end
    end

    -- Blogger: POST batchexecute (POST cannot be batched by http_get_batch).
    for idx, job in ipairs(bloggerJobs) do
        local rpcUrl = BLOGGER.batchexecuteUrl(job.sid, job.bl, tostring(10000 + idx))
        local pr = http_post(rpcUrl, BLOGGER.requestBody(job.token), {
            headers = BLOGGER.requestHeaders(),
        })
        if pr.success and type(pr.body) == "string" then
            local list, err = BLOGGER.parseResponse(pr.body)
            if type(list) == "table" and #list > 0 then
                local headers = { ["Referer"] = "https://www.blogger.com/" }
                for _, entry in ipairs(list) do
                    addJobSource(job, entry.url, entry.label, entry.mime or "mp4", headers)
                end
            else
                log_error("NontonAnime.id: blogger: " .. tostring(err) .. " — " .. (job.bloggerUrl or job.url))
            end
        else
            log_error("NontonAnime.id: blogger batchexecute failed (HTTP " .. tostring(pr.code) .. ") — "
                .. (job.bloggerUrl or job.url))
        end
    end

    -- vidhigh: tracking API is one GET batch for all targets.
    if #vidhighOrder > 0 then
        local refreshedHosts = {}
        for _, target in ipairs(vidhighOrder) do
            if not refreshedHosts[target.host] then
                refreshedHosts[target.host] = true
                local okKeys, keyErr = VIDHIGH.refreshKeys(target.host, target.slug)
                if not okKeys and not _vidhighRefreshReported[target.host] then
                    _vidhighRefreshReported[target.host] = true
                    log_error("NontonAnime.id: vidhigh: key refresh failed ("
                        .. tostring(keyErr) .. "), using fallback constants")
                end
            end
        end
        local requests, targets = {}, {}
        for _, target in ipairs(vidhighOrder) do
            local trackingUrl = VIDHIGH.trackingUrl(target.host, target.slug)
            if trackingUrl then
                requests[#requests + 1] = {
                    url = trackingUrl,
                    timeout = BATCH_TIMEOUT,
                    headers = VIDHIGH.trackingHeaders(target.host, target.slug),
                }
                targets[#targets + 1] = target
            else
                log_error("NontonAnime.id: vidhigh: cannot encrypt slug for " .. target.host .. "/" .. target.slug)
            end
        end
        local responses = {}
        if #requests > 0 then
            local batch = http_get_batch(requests, { timeout = BATCH_TIMEOUT })
            if type(batch) == "table" then responses = batch end
        end
        for idx, target in ipairs(targets) do
            local res = responses[idx]
            local ok = type(res) == "table" and (res.success or res.code == 204)
            if ok then
                local list, err = VIDHIGH.parseResponse(res.body, res.headers, target.host)
                if type(list) == "table" and #list > 0 then
                    for _, job in ipairs(target.jobs) do
                        for _, entry in ipairs(list) do
                            addJobSource(job, entry.url, entry.label, entry.mime or "hls",
                                entry.headers or { ["Referer"] = "https://" .. target.host .. "/" })
                        end
                    end
                else
                    for _, job in ipairs(target.jobs) do
                        log_error("NontonAnime.id: vidhigh: " .. tostring(err) .. " — "
                            .. target.host .. "/" .. target.slug)
                    end
                end
            else
                local code = type(res) == "table" and res.code or "?"
                for _, job in ipairs(target.jobs) do
                    log_error("NontonAnime.id: vidhigh request failed (HTTP " .. tostring(code) .. ") — "
                        .. target.host .. "/" .. target.slug)
                end
            end
        end
    end

    -- Финальная сборка в порядке слотов серверов (внутренний /stream/v2 —
    -- первым, если он в video_url), дедуп по URL.
    local sources, seenSource = {}, {}
    for _, job in ipairs(jobs) do
        for _, s in ipairs(job.sources or {}) do
            if not seenSource[s.url] then
                seenSource[s.url] = true
                local source = { url = s.url, quality = s.quality or job.name or "Stream" }
                if s.mime then source.mime = s.mime end
                if s.headers then source.headers = s.headers end
                sources[#sources + 1] = source
            end
        end
    end
    if #sources > 0 then return sources end

    -- Потока нет: если страница заблокирована — показываем сообщение сайта.
    local lock = html_select_first(r.body, ".lock-overlay")
    if lock then
        local titleEl = html_select_first(r.body, ".lock-title")
        local subEl = html_select_first(r.body, ".lock-subtitle")
        local title = titleEl and string_clean(html_text(titleEl.html)) or ""
        local subtitle = subEl and string_clean(html_text(subEl.html)) or ""
        if title == "" then title = "Episode locked" end
        show_error(title, subtitle)
        return {}
    end
    return {}
end
