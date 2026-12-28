-- NekoPoi (nekopoi.care) — видео-плагин (content_type = "video")
-- WordPress, тема ThemeNekopoi, индонезийский сайт хентай/JAV видео.
-- Каталог — лента всех категорий (главная, «Episode Terbaru»): карточки
-- #nk-episode-grid .nk-post-card (посты 2D/3D/JAV/L2D и эпизоды); фильтр
-- category переключает на архивы: серии /hentai/ и категории /category/…
-- (все с теми же карточками a.nk-search-item и пагинацией /page/N/).
-- Поиск — /?s=<q>&post_type=anime (смешаны серии, посты и статичные
-- страницы — статичные отсеиваются в isContentUrl).
-- Страница серии: мета-строки .nk-series-meta-list, эпизоды .nk-episode-grid
-- (a.nk-episode-card). Пост (эпизод/JAV/L2D/3D): .nk-post-header и
-- .nk-post-body .konten, «глав» у него нет — getChapterList отдаёт одну
-- главу-сам пост.
-- Плеер: #nk-player-tabs (метки серверов) + .nk-player-frame iframe:
-- DoodStream-клоны (playmogo/my3cloud/dood.*) через либу dood, прочие живые
-- хосты (bigwarp.cc, vidnest.live и др.) — общий page-резолвер; заведомо
-- мёртвые (stmpoi, videobin, streamruby, upstream, filemoon) — в SKIP_HOSTS.
--
-- Разведка селекторов и форматов — 2026-12-28 (curl по живым страницам).

id           = "nekopoi"
name         = "NekoPoi"
version      = "1.0.0"
baseUrl      = "https://nekopoi.care"
language     = "id"
content_type = "video"
-- Иконка — favicon сайта (проверен 200 image/png, 2166 байт).
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/nekopoi.png"

local SITE = "https://nekopoi.care"

-- ============ Guard: общие либы (новые сборки NoveLA) ============
-- Top-level обязан загрузиться без require_lib (иначе плагин молча исчезает
-- из списка источников) — либы грузятся лениво при первом обращении.
local _libs
local function LIB(id)
    if type(require_lib) ~= "function" then
        show_error("Requires NoveLA update", "This plugin needs the shared libraries")
        error("Requires NoveLA update (require_lib)", 0)
    end
    _libs = _libs or {}
    if not _libs[id] then _libs[id] = require_lib(id) end
    return _libs[id]
end

local function URLS() return LIB("urls") end
local function CATALOG() return LIB("catalog") end
local function FETCH() return LIB("fetch") end
local function META() return LIB("meta") end
local function DOOD() return LIB("dood") end

local function fetchPage(url)
    return FETCH().page(url, { timeout = 15000 })
end

-- Фон-картинка из inline-стиля: url('https://...') / url("...") / url(...).
local function bgUrl(style)
    if type(style) ~= "string" then return nil end
    return style:match("url%(%s*['\"]?([^'\")]+)")
end

-- ============ Каталог и поиск ============
-- Карточка: <a href="..." class="nk-search-item"> с .nk-search-thumb
-- (background-image) и h2. Статичные служебные страницы в выдаче поиска —
-- не контент: одиночный slug, которого нет в списке ниже.
local NON_CONTENT = {
    ["jadwal-new-hentai"] = true,
    ["hentai-list"]       = true,
    ["jav-list"]          = true,
    ["genre-list"]        = true,
    ["privacy-policy"]    = true,
    ["2257-2"]            = true,
    ["random"]            = true,
    ["category"]          = true,
    ["genres"]            = true,
    ["genre"]             = true,
    ["page"]              = true,
    ["hentai"]            = true,
    ["jav"]               = true,
    ["anime"]             = true,
}

local function isContentUrl(url)
    local path = url:match("^https?://[^/]+(/[^?#]*)")
    if not path then return false end
    if path:match("^/hentai/[^/]+/?$") then return true end
    local slug = path:match("^/([^/]+)/?$")
    if not slug then return false end
    slug = slug:lower()
    if NON_CONTENT[slug] or slug:sub(1, 3) == "wp-" then return false end
    return true
end

-- Карточка поиска и архивов категорий: a.nk-search-item с .nk-search-thumb
-- (background-image) и h2.
local function parseCards(body)
    local items, seen = {}, {}
    if type(body) ~= "string" then return items end
    for _, card in ipairs(html_select(body, "a.nk-search-item[href]")) do
        local href = URLS().absUrl(SITE, card.href)
        if href ~= "" and not seen[href] and isContentUrl(href) then
            local titleEl = html_select_first(card.html, "h2")
            local title = titleEl and string_clean(html_text(titleEl.html)) or ""
            if title ~= "" then
                seen[href] = true
                local cover = bgUrl(html_attr(card.html, ".nk-search-thumb", "style"))
                if not cover then
                    cover = html_attr(card.html, ".nk-search-thumb img", "src")
                end
                local item = { title = title, url = href }
                if type(cover) == "string" and cover ~= "" then
                    item.cover = URLS().absUrl(SITE, cover)
                end
                items[#items + 1] = item
            end
        end
    end
    return items
end

-- Карточка главной ленты: #nk-episode-grid .nk-post-card (там ровно 10
-- постов; блок «Info Terkini» с такими же .nk-post-card лежит вне сетки).
local function parsePostCards(body)
    local items, seen = {}, {}
    if type(body) ~= "string" then return items end
    for _, card in ipairs(html_select(body, "#nk-episode-grid .nk-post-card")) do
        local link = html_select_first(card.html, ".nk-post-meta h2 a[href]")
        local href = link and URLS().absUrl(SITE, link.href) or ""
        if href ~= "" and not seen[href] and isContentUrl(href) then
            local title = string_clean(html_text(link.html))
            if title ~= "" then
                seen[href] = true
                local item = { title = title, url = href }
                local cover = bgUrl(html_attr(card.html, ".nk-thumb-crop", "style"))
                if type(cover) == "string" and cover ~= "" then
                    item.cover = URLS().absUrl(SITE, cover)
                end
                items[#items + 1] = item
            end
        end
    end
    return items
end

local function hasNextPage(body)
    return string.find(body, 'class="next page-numbers"', 1, true) ~= nil
end

function getCatalogList(index)
    index = tonumber(index) or 0
    local url = SITE .. "/"
    if index > 0 then url = SITE .. "/page/" .. CATALOG().nextIndex(index) .. "/" end
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parsePostCards(body)
    if #items == 0 then return { items = {}, hasNext = false } end
    return { items = items, hasNext = hasNextPage(body) }
end

-- Архивы категорий (все на .nk-search-item + пагинации /page/N/).
local CATEGORY_PATHS = {
    series           = "/hentai/",
    hentai           = "/category/hentai/",
    ["2d-animation"] = "/category/2d-animation/",
    ["3d-hentai"]    = "/category/3d-hentai/",
    jav              = "/category/jav/",
    ["jav-cosplay"]  = "/category/jav-cosplay/",
}

function getFilterList()
    return {
        {
            type         = "select",
            key          = "category",
            label        = "Category",
            defaultValue = "",
            options      = {
                { value = "",             label = "All" },
                { value = "series",       label = "Hentai Series" },
                { value = "hentai",       label = "Hentai" },
                { value = "2d-animation", label = "2D Animation" },
                { value = "3d-hentai",    label = "3D Hentai" },
                { value = "jav",          label = "JAV" },
                { value = "jav-cosplay",  label = "JAV Cosplay" },
            },
        },
    }
end

-- Значение select приходит строкой или таблицей из одного элемента.
function getCatalogFiltered(index, filters)
    index = tonumber(index) or 0
    local category = filters and filters["category"]
    if type(category) == "table" then category = category[1] end
    local path = type(category) == "string" and CATEGORY_PATHS[category] or nil
    if not path then return getCatalogList(index) end
    local url = SITE .. path
    if index > 0 then url = url .. "page/" .. CATALOG().nextIndex(index) .. "/" end
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    if #items == 0 then return { items = {}, hasNext = false } end
    return { items = items, hasNext = hasNextPage(body) }
end

function getCatalogSearch(index, query)
    index = tonumber(index) or 0
    if type(query) ~= "string" or query == "" then
        return { items = {}, hasNext = false }
    end
    -- WAF сайта отвечает 403 на `[`/`]` в строке запроса (проверено:
    -- ?s=%5B3D%5D → 403 0B, ?s=3D → 200), поэтому скобки из названий
    -- вида «[3D] …» вырезаем до кодирования.
    local clean = string_clean((string.gsub(query, "[%[%]]", " ")))
    if clean == "" then return { items = {}, hasNext = false } end
    local q = url_encode(clean)
    local url
    if index > 0 then
        url = SITE .. "/page/" .. CATALOG().nextIndex(index) .. "/?s=" .. q .. "&post_type=anime"
    else
        url = SITE .. "/?s=" .. q .. "&post_type=anime"
    end
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    local items = parseCards(body)
    if #items == 0 then return { items = {}, hasNext = false } end
    return { items = items, hasNext = hasNextPage(body) }
end

-- ============ Метаданные серии/поста ============
-- Строки .nk-series-meta-list: <li><b>Статус</b>: значение</li>.
local function metaRows(body)
    local rows = {}
    for _, li in ipairs(html_select(body, ".nk-series-meta-list li")) do
        local full = string_clean(html_text(li.html))
        local b = html_select_first(li.html, "b")
        local label = b and string_clean(html_text(b.html)) or ""
        if label ~= "" then
            local value = ""
            if full:sub(1, #label) == label then
                value = string_clean((full:sub(#label + 1):gsub("^[%s:]+", "")))
            end
            rows[#rows + 1] = { label = label, value = value }
        end
    end
    return rows
end

local function metaValue(body, label)
    local want = label:lower()
    for _, row in ipairs(metaRows(body)) do
        if row.label:lower() == want then
            return row.value ~= "" and row.value or nil
        end
    end
    return nil
end

-- Даты сайта: «25 Desember 2026», «Jumat, 25 Desember 2026», «Dec 25, 2026»,
-- «Dec 4, 2026». meta.normalizeDate имена месяцев не разбирает — карта своя.
local MONTHS = {
    januari = 1, january = 1, jan = 1,
    februari = 2, february = 2, feb = 2,
    maret = 3, march = 3, mar = 3,
    april = 4, apr = 4,
    mei = 5, may = 5,
    juni = 6, june = 6, jun = 6,
    juli = 7, july = 7, jul = 7,
    agustus = 8, august = 8, aug = 8,
    september = 9, sep = 9, sept = 9,
    oktober = 10, october = 10, okt = 10, oct = 10,
    november = 11, nopember = 11, nov = 11,
    desember = 12, december = 12, des = 12, dec = 12,
}

local function parseDate(raw)
    if type(raw) ~= "string" then return nil end
    local s = raw:lower()
    local d, mon, y = s:match("(%d%d?)%s+([%a]+)%.?,?%s+(%d%d%d%d)")
    if not d then
        mon, d, y = s:match("([%a]+)%.?%s+(%d%d?),?%s+(%d%d%d%d)")
    end
    if not (d and mon and y) then return nil end
    local m = MONTHS[mon]
    if not m then return nil end
    return string.format("%s-%02d-%02d", y, m, tonumber(d))
end

function getBookTitle(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".nk-post-header h1")
    if el then
        local text = string_clean(html_text(el.html))
        if text ~= "" then return text end
    end
    el = html_select_first(body, ".nk-series-synopsis b")
    if el then
        local text = string_clean(html_text(el.html))
        if text ~= "" then return text end
    end
    local og = html_attr(body, 'meta[property="og:title"]', "content")
    if type(og) == "string" and og ~= "" then return string_clean(og) end
    return nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local url = html_attr(body, 'meta[property="og:image"]', "content")
    if type(url) ~= "string" or url == "" then
        url = bgUrl(html_attr(body, ".nk-series-poster", "style"))
    end
    if type(url) ~= "string" or url == "" then
        url = html_attr(body, ".nk-featured-img img", "src")
    end
    if type(url) ~= "string" or url == "" then return nil end
    local cover = URLS().absUrl(SITE, url)
    return cover ~= "" and cover or nil
end

function getBookDescription(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local paras = {}
    for _, p in ipairs(html_select(body, ".nk-series-synopsis p")) do
        local text = string_trim(html_text(p.html))
        if text ~= "" then paras[#paras + 1] = text end
    end
    if #paras > 0 then return table.concat(paras, "\n\n") end
    local cont = html_select_first(body, ".nk-post-body .konten")
    if cont then
        local text = string_trim(html_text(cont.html))
        if text ~= "" then return text end
    end
    return nil
end

function getBookStatus(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    return metaValue(body, "Status")
end

function getBookRating(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local value = metaValue(body, "Skor")
    if not value then return nil end
    -- Голое «7.00» тестер (и приложение) читают как рейтинг из 5 — нужна шкала.
    if not META().rating(value) then return nil end
    return "Rating: " .. value .. "/10"
end

function getBookGenres(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local anchors = html_select(body, ".nk-series-meta-list a[href*='/genres/']")
    if #anchors > 0 then
        return META().collectGenres(anchors, { clean = true })
    end
    -- У поста жанры строкой «Genre : A, B.» в .konten (точка в конце строки).
    for _, p in ipairs(html_select(body, ".nk-post-body .konten p")) do
        local text = string_clean(html_text(p.html))
        local list = text:match("^Genre%s*:%s*(.+)$")
        if list then
            local out, seen = {}, {}
            for part in list:gmatch("[^,]+") do
                local name = string_clean(part):gsub("%.$", "")
                if name ~= "" and not seen[name] then
                    seen[name] = true
                    out[#out + 1] = name
                end
            end
            if #out > 0 then return out end
        end
    end
    return {}
end

function getBookAuthor(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local author = metaValue(body, "Produser")
    if author then return author end
    -- У одиночных постов производитель строкой «Producers : X» в .konten.
    for _, p in ipairs(html_select(body, ".nk-post-body .konten p")) do
        local text = string_clean(html_text(p.html))
        local value = text:match("^Producers?%s*:%s*(.+)$")
        if value then
            value = string_clean((value:gsub("%.$", "")))
            if value ~= "" then return value end
        end
    end
    return nil
end

function getBookLastUpdate(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local latest = nil
    for _, el in ipairs(html_select(body, ".nk-episode-card-date")) do
        local d = parseDate(string_clean(html_text(el.html)))
        if d and (not latest or d > latest) then latest = d end
    end
    if latest then return latest end
    local tayang = parseDate(metaValue(body, "Tayang") or "")
    if tayang then return tayang end
    local meta = html_select_first(body, ".nk-post-header-meta")
    if meta then return parseDate(string_clean(html_text(meta.html))) end
    return nil
end

local EXTRA_LABELS = {
    ["judul jepang"] = "Japanese Title",
    ["produser"]     = "Producer",
    ["durasi"]       = "Duration",
    ["episode"]      = "Episodes",
    ["jenis"]        = "Type",
}

function getBookExtras(bookUrl)
    local extras = {}
    local body = fetchPage(bookUrl)
    if not body then return extras end
    for _, row in ipairs(metaRows(body)) do
        local name = EXTRA_LABELS[row.label:lower()]
        if name and row.value ~= "" then extras[name] = row.value end
    end
    return extras
end

-- ============ Список глав ============
-- Серия: карточки .nk-episode-grid a.nk-episode-card (DOM уже по возрастанию,
-- но сортируем по номеру эпизода). Пост без сетки эпизодов — сам себе глава.
function getChapterList(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local cards = html_select(body, ".nk-episode-grid a.nk-episode-card")
    if #cards > 0 then
        local rows, seen, order = {}, {}, 0
        for i, card in ipairs(cards) do
            local href = URLS().absUrl(SITE, card.href)
            if href ~= "" and not seen[href] then
                seen[href] = true
                order = order + 1
                local titleEl = html_select_first(card.html, ".nk-episode-card-title")
                local title = titleEl and string_clean(html_text(titleEl.html)) or ""
                local badgeEl = html_select_first(card.html, ".nk-episode-badge")
                local badge = badgeEl and string_clean(html_text(badgeEl.html)) or ""
                local num = tonumber(badge:match("Ep%s*(%d+)")) or tonumber(title:match("Episode%s*(%d+)"))
                if title == "" then title = "Episode " .. tostring(num or i) end
                rows[#rows + 1] = { title = title, url = href, num = num or 0, order = order }
            end
        end
        table.sort(rows, function(a, b)
            if a.num ~= b.num then return a.num < b.num end
            return a.order < b.order
        end)
        local chapters = {}
        for _, row in ipairs(rows) do
            chapters[#chapters + 1] = { title = row.title, url = row.url }
        end
        return chapters
    end
    if string.find(bookUrl, "/hentai/", 1, true) then return {} end
    local el = html_select_first(body, ".nk-post-header h1")
    local title = el and string_clean(html_text(el.html)) or ""
    if title == "" then title = getBookTitle(bookUrl) or bookUrl end
    return { { title = title, url = bookUrl } }
end

-- ============ Потоки эпизода ============
-- DoodStream-клоны (playmogo.com, my3cloud.com, dood.*, dsvplay) — либа dood;
-- прочие хосты — page-резолвер (готовые m3u8/mp4 в теле, включая packed-JS).
local DOOD_KEYS = { "playmogo", "my3cloud", "dood", "dsvplay" }

local function isDoodHost(url)
    local low = url:lower()
    for _, key in ipairs(DOOD_KEYS) do
        if string.find(low, key, 1, true) then return true end
    end
    return false
end

-- Мёртвые/неразбираемые хосты — отсекаются ДО сетевого запроса (причина
-- обязательна). Проверено живьём 2026-12-28:
--   stmpoi.com, videobin.co — DNS NXDOMAIN;
--   streamruby.com — «File was locked by administrator» (и в libs/helpers/sources.lua);
--   upstream.to — самоподписанный TLS-сертификат (curl rc=60);
--   filemoon.sx — SPA «Byse Frontend», прямой ссылки в HTML нет, а либа
--      bysekoze привязана к своему домену и тут не применима.
local SKIP_HOSTS = {
    ["stmpoi.com"]     = "DNS не резолвится (NXDOMAIN)",
    ["videobin.co"]    = "DNS не резолвится (NXDOMAIN)",
    ["streamruby.com"] = "file locked by administrator",
    ["upstream.to"]    = "самоподписанный TLS-сертификат",
    ["filemoon.sx"]    = "SPA Byse Frontend, прямой ссылки в HTML нет",
}

-- Точное совпадение хоста или его поддомен (www. и т.п.).
local function skipReason(host)
    local value = SKIP_HOSTS[host]
    if value ~= nil then return value end
    for key, reason in pairs(SKIP_HOSTS) do
        if #host > #key + 1 and host:sub(-#key - 1) == "." .. key then
            return reason
        end
    end
    return nil
end

local function resolvePage(body)
    if type(body) ~= "string" then return {} end
    local flat = body:gsub("\\/", "/")
    if rawget(_G, "unpack_packed") ~= nil then
        local un = unpack_packed(flat)
        if un ~= "" then flat = flat .. "\n" .. un end
    end
    local out, seen = {}, {}
    local function take(pattern)
        for url in flat:gmatch(pattern) do
            if not seen[url] then
                seen[url] = true
                out[#out + 1] = { url = url }
            end
        end
    end
    -- До расширения не должно быть `?`: иначе хвост вида ?r_file=chunklist.m3u8
    -- ловится как поток (тот же приём, что в id/anichin.lua).
    take('https://[^"\'%s?]+%.m3u8[^"\'%s]*')
    take('https://[^"\'%s?]+%.mp4[^"\'%s]*')
    return out
end

local function resolveDood(embedUrl, body)
    local url, mime = DOOD().resolveDood(embedUrl, body)
    if not url then
        log_error("Nekopoi: dood: failed to resolve " .. tostring(embedUrl))
        return {}
    end
    return { { url = url, mime = mime } }
end

function getVideoList(episodeUrl)
    local r = http_get(episodeUrl, { timeout = 15000 })
    if not r.success then
        log_error("Nekopoi: episode request failed (HTTP " .. tostring(r.code) .. ") " .. tostring(episodeUrl))
        return {}
    end
    local frames = html_select(r.body, ".nk-player-frame iframe[src]")
    local tabs = html_select(r.body, "#nk-player-tabs a[href^='#nk-stream-']")
    local requests, jobs, seen = {}, {}, {}
    for i, frame in ipairs(frames) do
        local embed = URLS().absUrl(SITE, frame.src)
        if embed ~= "" and not seen[embed] then
            seen[embed] = true
            local host = URLS().hostOf(embed)
            local reason = skipReason(host)
            if reason then
                log_error("Nekopoi: skip " .. host .. " — " .. reason)
            else
                local tab = tabs[i]
                local label = tab and string_clean(html_text(tab.html)) or ""
                if label == "" then label = "Server " .. tostring(i) end
                local job = { label = label }
                if isDoodHost(embed) then
                    job.resolver = "dood"
                    job.referer = embed
                else
                    job.resolver = "page"
                    job.referer = URLS().origin(embed)
                end
                requests[#requests + 1] = { url = embed, timeout = 20000 }
                jobs[#jobs + 1] = job
            end
        end
    end
    if #requests == 0 then return {} end

    -- Один батч на все embed: playmogo за CF-челленджем, ему нужен запас
    -- времени на автоматический обход движка (http_get_batch делает его сам).
    local responses = http_get_batch(requests, { timeout = 20000 })
    if type(responses) ~= "table" then return {} end

    local sources, seenSrc = {}, {}
    for i, job in ipairs(jobs) do
        local res = responses[i]
        if type(res) ~= "table" or not res.success or type(res.body) ~= "string" then
            local code = type(res) == "table" and res.code or "?"
            log_error("Nekopoi: " .. job.resolver .. " request failed (HTTP " .. tostring(code) .. ")")
        else
            local ok, list
            if job.resolver == "dood" then
                ok, list = pcall(resolveDood, requests[i].url, res.body)
            else
                ok, list = pcall(resolvePage, res.body)
            end
            if not ok then
                log_error("Nekopoi: " .. job.resolver .. " resolver error: " .. tostring(list))
            elseif type(list) == "table" then
                if #list == 0 then
                    log_error("Nekopoi: no stream in " .. job.resolver .. " response for " .. requests[i].url)
                end
                for _, src in ipairs(list) do
                    if type(src) == "table" and type(src.url) == "string" and src.url ~= ""
                        and not seenSrc[src.url] then
                        seenSrc[src.url] = true
                        local source = { url = src.url, quality = job.label }
                        if src.mime then source.mime = src.mime end
                        if job.referer then source.headers = { ["Referer"] = job.referer } end
                        sources[#sources + 1] = source
                    end
                end
            end
        end
    end
    return sources
end
