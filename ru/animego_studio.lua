-- AnimeGO (studio) — видео-плагин NoveLA (content_type = "video")
-- Сайт: https://animego.studio (DLE). Каталог — корень + /page/<N>/, книга —
-- /<id>-<slug>.html.
--
-- Защита — Anubis (Techaro), не Cloudflare: GET страницы отвечает 307 на
-- /.within.website/?redir=...; в челлендж-странице JSON
-- `anubis_challenge` (rules.difficulty, challenge.id/randomData) и
-- `anubis_base_prefix` (у animego.studio пустой). Плагин сам считает PoW
-- sha256(randomData .. nonce) и дергает
-- /.within.website/x/cmd/anubis/api/pass-challenge, куку хранит jar движка.
-- pw_solve движка — другой алгоритм (memory-hard byse), здесь не годится.
--
-- Доказательства (замерено 2026-12-08):
--   getCatalogList   | /page/2/                  | div.item-main            | 12 карточек, 654 страницы
--   catalog hasNext  | /page/654/                | a.pagination__btn--next  | на последней — span без href
--   getCatalogSearch | POST /index.php?do=search | div.item-main           | 12 карточек; search_start=<page>
--   search hasNext   | POST search_start=5 (стр. 5 «звезд») | a i.pagination__btn--next | None — span без ссылки
--   getCatalogFiltered | /action/, /movie/, /ongoing/, /xfsearch/shikimori_season/Зима 2020/ | div.item-main | 12 карточек
--   filters paginate | /action/page/2/           | div.item-main            | другой первый тайтл
--   getBookTitle     | /7150-pozhiratel-zvezd-2.html | h1.item-page__title  | «Пожиратель звёзд 2 сезон»
--   getBookCover...  | там же                    | meta[property=og:image]  | .../pozhiratel-zvezd-2.webp
--   getBookDescr...  | там же                    | .page__text .full-text   | полный синопсис (meta обрезан)
--   getBookStatus    | ul.item__list a           | /zavershen/ → «Завершён» | /ongoing/ → «Онгоинг»
--   getBookRating    | li «Shikimori:»           | span.bolder              | 8,28 → "8.28/10"
--   getChapterList   | plapi.cdnvideohub.com playlist | items[].season/episode | 2:26, vt в корне
--   getVideoList     | CVH /video/<vkId>?vt=<vt> | sources.hlsUrl           | okcdn, без Referer
--   Kodik-фолбэк     | .series-options div.season-N option | data-title     | только если CVH-плеера нет

content_type = "video"
id           = "animego_studio"
name         = "AnimeGO (studio)"
version      = "1.0.0"
baseUrl      = "https://animego.studio"
language     = "ru"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/animego_studio.png"

-- ── GUARD: старые сборки без require_lib / sha256 ──
-- Top-level обязан загрузиться без новых API, иначе плагин молча исчезает из
-- списка источников: либы грузятся через pcall, ошибка поднимается из
-- публичных функций (show_error асинхронный → сразу error(..., 0)).
local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(name)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, name)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local URLS    = tryLib("urls")
local META    = tryLib("meta")
local SOURCES = tryLib("sources")
local HLS     = tryLib("hls")
local CATALOG = tryLib("catalog")
local CVH     = tryLib("cvh")
local KODIK   = tryLib("kodik")

local function ensureEngine()
    local missing = {}
    if not HAS_LIBS then missing[#missing + 1] = "require_lib" end
    if rawget(_G, "sha256") == nil then missing[#missing + 1] = "sha256" end
    local libs = {
        { "urls", URLS }, { "meta", META },
        { "sources", SOURCES }, { "hls", HLS }, { "catalog", CATALOG },
        { "cvh", CVH }, { "kodik", KODIK },
    }
    for _, l in ipairs(libs) do
        if l[2] == nil then missing[#missing + 1] = l[1] end
    end
    if #missing > 0 then
        show_error("Please update NoveLA",
            "This plugin needs new functions or libraries (" .. table.concat(missing, ", ") ..
            "). Please update the application to the latest version." ..
            (libErr and (" " .. libErr) or ""))
        error("A newer version of the application is required: " .. table.concat(missing, ","), 0)
    end
end

local SEARCH_PER_PAGE = 12
local CVH_API      = "https://plapi.cdnvideohub.com/api/v1/player/sv"
local KODIK_HOST   = "https://kodikplayer.com"

-- CVH API требует Referer сайта: без него playlist отвечает 404, /video — 403
-- (замерено 2026-12-08). Сам hlsUrl okcdn играется без заголовков, поэтому
-- поток выдаётся без headers (см. libs/hosters/cvh.lua).
local CVH_HDR      = { ["Referer"] = "https://animego.studio/", ["Accept"] = "application/json" }
local BATCH_TIMEOUT = 8000
local CVH_TIMEOUT   = 6000

-- ── Anubis PoW ──
local ANUBIS_API   = "/.within.website/x/cmd/anubis/api/pass-challenge"
local POW_BUDGET_MS = 15000

local function isChallenge(body)
    return type(body) == "string" and body:find('id="anubis_challenge"', 1, true) ~= nil
end

-- JSON из <script id="..."> челлендж-страницы.
local function scriptJson(html, id)
    local raw = html:match('<script[^>]*id="' .. id .. '"[^>]*>(.-)</script>')
    if not raw then return nil end
    local ok, val = pcall(json_parse, raw)
    if not ok then return nil end
    return val
end

-- nonce: sha256(randomData..nonce) начинается с difficulty hex-нулей.
-- sha256 движка отдаёт сырые байты, hex собирается для ответа сервера.
local function solvePow(randomData, difficulty)
    if type(sha256) ~= "function" or type(randomData) ~= "string" then return nil end
    local fullBytes  = math.floor(difficulty / 2)
    local oddNibble  = (difficulty % 2) == 1
    local started    = os_time()
    local nonce      = 0
    while true do
        local h = sha256(randomData .. tostring(nonce))
        local ok = true
        for i = 1, fullBytes do
            if string.byte(h, i) ~= 0 then ok = false break end
        end
        if ok and oddNibble then
            local b = string.byte(h, fullBytes + 1)
            if not b or b >= 16 then ok = false end
        end
        if ok then
            local hex = {}
            for i = 1, 32 do hex[i] = string.format("%02x", string.byte(h, i)) end
            return table.concat(hex), nonce
        end
        nonce = nonce + 1
        if nonce % 256 == 0 and (os_time() - started) > POW_BUDGET_MS then
            log_error("AnimeGO: Anubis PoW не сошёлся за " .. POW_BUDGET_MS .. " мс (difficulty " ..
                tostring(difficulty) .. ")")
            return nil
        end
    end
end

-- Проходит челлендж в том же origin; Set-Cookie кладёт jar движка.
-- UNVERIFIED: текущая сборка движка (PluginHttpClient) сама решает Anubis
-- (markers=id="anubis_challenge", pass-challenge в трейсе), поэтому этот путь
-- живьём не срабатывал; формула PoW сверена с замером — nonce/hash совпали.
local function passChallenge(url, html)
    local chal = scriptJson(html, "anubis_challenge")
    if type(chal) ~= "table" then return false end
    local rules = type(chal.rules) == "table" and chal.rules or {}
    local c     = type(chal.challenge) == "table" and chal.challenge or {}
    local difficulty = tonumber(rules.difficulty)
    if not difficulty or type(c.randomData) ~= "string" or type(c.id) ~= "string" then
        log_error("AnimeGO: не разобрал Anubis-челлендж")
        return false
    end
    local started = os_time()
    local response, nonce = solvePow(c.randomData, difficulty)
    if not response then return false end
    local elapsed = math.max(1, os_time() - started)

    local prefix = scriptJson(html, "anubis_base_prefix")
    if type(prefix) ~= "string" then prefix = "" end
    local origin = url:match("^(https?://[^/]+)") or baseUrl
    local redir  = url:match("^https?://[^/]+(/.*)$") or "/"

    local passUrl = origin .. prefix .. ANUBIS_API
        .. "?id=" .. url_encode(c.id)
        .. "&response=" .. response
        .. "&nonce=" .. tostring(nonce)
        .. "&redir=" .. url_encode(redir)
        .. "&elapsedTime=" .. tostring(elapsed)
    local r = http_get(passUrl, {
        headers = { ["Referer"] = url, ["Accept"] = "text/html" },
        timeout = 15000,
    })
    log_info("AnimeGO: anubis event=pass-challenge status=" .. tostring(r and r.code) ..
        " difficulty=" .. tostring(difficulty) .. " nonce=" .. tostring(nonce))
    return r ~= nil and r.success == true
end

-- Сессионный кэш страниц (аналог fetch.page): fetch.page не годится —
-- челлендж-страница приходит как успешный 200 и попала бы в кэш либы, а
-- после PoW тот же URL отдаёт контент.
local _pages = {}

local function page(url, config)
    local cached = _pages[url]
    if cached ~= nil then return cached end
    local r = http_get(url, config)
    local tries = 0
    while r.success and isChallenge(r.body) and tries < 3 do
        tries = tries + 1
        if not passChallenge(url, r.body) then break end
        -- buster: обходит GET-кэш движка, если он запомнил челлендж по URL
        local sep = url:find("?", 1, true) and "&" or "?"
        r = http_get(url .. sep .. "_anubis=" .. tostring(tries), config)
    end
    if not r.success then
        log_error("AnimeGO: GET " .. tostring(r.code) .. " " .. url)
        return nil
    end
    if isChallenge(r.body) then
        log_error("AnimeGO: Anubis-челлендж не пройден: " .. url)
        return nil
    end
    _pages[url] = r.body
    return r.body
end

-- POST через тот же Anubis-путь: челлендж приходит телом 200, PoW и cookie
-- переиспользуются из page(). Своя кэш-таблица: ключ — url + тело запроса.
local _posts = {}

local function postPage(url, body)
    local key = url .. "\n" .. body
    local cached = _posts[key]
    if cached ~= nil then return cached end
    local r = http_post(url, body)
    local tries = 0
    while r.success and isChallenge(r.body) and tries < 3 do
        tries = tries + 1
        if not passChallenge(url, r.body) then break end
        r = http_post(url, body)
    end
    if not r.success then
        log_error("AnimeGO: POST " .. tostring(r.code) .. " " .. url)
        return nil
    end
    if isChallenge(r.body) then
        log_error("AnimeGO: Anubis-челлендж не пройден (POST): " .. url)
        return nil
    end
    _posts[key] = r.body
    return r.body
end

-- ── Каталог ──
local function parseCards(html)
    local items = {}
    for _, card in ipairs(html_select(html, "div.item-main")) do
        local a = html_select_first(card.html, "a.item-main__title")
        local href = a and a:attr("href")
        if type(href) == "string" and href ~= "" and a.text ~= "" then
            local img = html_select_first(card.html, ".item-main__img img")
            local ratingEl = html_select_first(card.html, ".item__ext-rating-item.kp")
            local rating
            if ratingEl then
                local v = META.rating(ratingEl.text)
                if v then rating = string.format("%.2f/10", v) end
            end
            items[#items + 1] = {
                title  = string_clean(a.text),
                url    = URLS.absUrl(baseUrl, href),
                cover  = img and URLS.absUrl(baseUrl, img:attr("src")) or nil,
                rating = rating,
            }
        end
    end
    return items
end

-- Следующая страница: на последней кнопка — span без ссылки (и в каталоге, и
-- в выдаче поиска, где ссылки листаются через list_submit).
local function hasNextPage(body)
    return html_select_first(body, "a i.pagination__btn--next") ~= nil
end

-- Каталог и любой фильтр-путь листаются дописыванием page/<N>/.
local function listUrl(path, index)
    local pageNo = CATALOG.nextIndex(index)
    if pageNo > 1 then path = path .. "page/" .. pageNo .. "/" end
    return baseUrl .. path
end

function getCatalogList(index)
    ensureEngine()
    local body = page(listUrl("/", index))
    if not body then return { items = {}, hasNext = false } end
    return { items = parseCards(body), hasNext = hasNextPage(body) }
end

-- DLE full search: POST на /index.php?do=search. Номер страницы задаёт
-- search_start (= страница, 1-based; замерено: 2 → «13 - 24», 5 → «49 - 60»),
-- result_from — индекс первого результата, 12 на страницу.
-- Счётчик «найдено N ответов» врёт (при N=60 выдача продолжается за 5-й
-- страницей), поэтому hasNext берётся из пагинации: на последней странице
-- кнопка «далее» превращается в span.
function getCatalogSearch(index, query)
    ensureEngine()
    local pageNo = (index or 0) + 1
    local body = postPage(baseUrl .. "/index.php?do=search",
        "do=search&subaction=search&full_search=1&story=" .. url_encode(query) ..
        "&searchuser=&catlist[]=0&titleonly=0&searchdate=0&beforeafter=after" ..
        "&replyless=0&replylimit=0&showposts=0&sortby=date&resorder=desc" ..
        "&search_start=" .. pageNo ..
        "&result_from=" .. ((pageNo - 1) * SEARCH_PER_PAGE + 1))
    if not body then return { items = {}, hasNext = false } end
    return { items = parseCards(body), hasNext = hasNextPage(body) }
end

-- ── Фильтры ──
-- Сайт фильтрует одним таксономическим путём: жанр/тип/статус — /<slug>/,
-- сезон — /xfsearch/shikimori_season/<«Зима 2020»>/. Один сегмент за раз,
-- поэтому берём первый выбранный. Пагинация любого пути — дописать
-- page/<N>/ (замерено 2026-12-09 на /action/, /movie/, /ongoing/ и сезоне).
-- Значения сняты с меню и футера сайта; каждая опция проверена живьём —
-- выдача непустая.
local GENRE_OPTIONS = {
    { value = "action",         label = "Экшен" },
    { value = "adventures",     label = "Приключения" },
    { value = "madness",        label = "Безумие" },
    { value = "martial-arts",   label = "Боевые искусства" },
    { value = "vampires",       label = "Вампиры" },
    { value = "military",       label = "Военное" },
    { value = "harem",          label = "Гарем" },
    { value = "demons",         label = "Демоны" },
    { value = "detective",      label = "Детектив" },
    { value = "kids",           label = "Детское" },
    { value = "drama",          label = "Драма" },
    { value = "game",           label = "Игры" },
    { value = "historical",     label = "Исторический" },
    { value = "comedy",         label = "Комедия" },
    { value = "space",          label = "Космос" },
    { value = "magic",          label = "Магия" },
    { value = "cars",           label = "Машины" },
    { value = "mecha",          label = "Меха" },
    { value = "music",          label = "Музыка" },
    { value = "parody",         label = "Пародия" },
    { value = "everyday-life",  label = "Повседневность" },
    { value = "police",         label = "Полиция" },
    { value = "psychological",  label = "Психологическое" },
    { value = "romance",        label = "Романтика" },
    { value = "samurai",        label = "Самураи" },
    { value = "supernatural",   label = "Сверхъестественное" },
    { value = "shoujo",         label = "Сёдзё" },
    { value = "shoujo-ai",      label = "Сёдзё Ай" },
    { value = "shounen",        label = "Сёнэн" },
    { value = "sports",         label = "Спорт" },
    { value = "super-power",    label = "Супер сила" },
    { value = "seinen",         label = "Сэйнэн" },
    { value = "thriller",       label = "Триллер" },
    { value = "horrors",        label = "Ужасы" },
    { value = "sci-fi",         label = "Фантастика" },
    { value = "fantasy",        label = "Фэнтези" },
    { value = "school",         label = "Школа" },
}

local TYPE_OPTIONS = {
    { value = "movie",     label = "Фильмы" },
    { value = "tv-series", label = "Сериалы" },
    { value = "ona",       label = "ONA" },
    { value = "ova",       label = "OVA" },
    { value = "special",   label = "Спешл" },
}

local STATUS_OPTIONS = {
    { value = "ongoing",   label = "Онгоинг" },
    { value = "zavershen", label = "Завершён" },
}

-- Зима/Весна/Лето/Осень 2018–2026: сайт отдаёт ссылки на сезоны только с
-- карточек тайтлов, списка сезонов нет.
local SEASON_OPTIONS = {}
for _, year in ipairs({ 2018, 2019, 2020, 2021, 2022, 2023, 2024, 2025, 2026 }) do
    for _, season in ipairs({ "Зима", "Весна", "Лето", "Осень" }) do
        SEASON_OPTIONS[#SEASON_OPTIONS + 1] = { value = season .. " " .. year, label = season .. " " .. year }
    end
end

local function withAll(options)
    local out = { { value = "", label = "Любой" } }
    for _, o in ipairs(options) do out[#out + 1] = o end
    return out
end

function getFilterList()
    ensureEngine()
    return {
        { type = "select", key = "genre",  label = "Жанр",  defaultValue = "", options = withAll(GENRE_OPTIONS) },
        { type = "select", key = "type",   label = "Тип",   defaultValue = "", options = withAll(TYPE_OPTIONS) },
        { type = "select", key = "status", label = "Статус", defaultValue = "", options = withAll(STATUS_OPTIONS) },
        { type = "select", key = "season", label = "Сезон", defaultValue = "", options = withAll(SEASON_OPTIONS) },
    }
end

-- url_encode — form-encoding: пробел станет "+", а в пути xfsearch это 404
-- (замерено), поэтому "+" переводим в "%20".
local function pathEncode(value)
    return (url_encode(value):gsub("%+", "%%20"))
end

local FILTER_KEYS = { "genre", "type", "status", "season" }

-- Приложение отдаёт select-значение строкой; тестер — таблицей-массивом.
local function filterValue(filters, key)
    local v = filters and filters[key]
    if type(v) == "table" then v = v[1] end
    if type(v) ~= "string" or v == "" then return nil end
    return v
end

function getCatalogFiltered(index, filters)
    ensureEngine()
    -- Один таксономический путь за раз: берём первый выбранный.
    local path
    for _, key in ipairs(FILTER_KEYS) do
        local value = filterValue(filters, key)
        if value then
            path = key == "season"
                and ("/xfsearch/shikimori_season/" .. pathEncode(value) .. "/")
                or ("/" .. pathEncode(value) .. "/")
            break
        end
    end
    local body = page(listUrl(path or "/", index))
    if not body then return { items = {}, hasNext = false } end
    return { items = parseCards(body), hasNext = hasNextPage(body) }
end

-- ── Тайтл ──
local LIST_SELECTOR = "ul.item__list li"

local function listValue(body, label)
    for _, li in ipairs(html_select(body, LIST_SELECTOR)) do
        if li.text:find(label, 1, true) then return li end
    end
    return nil
end

function getBookTitle(bookUrl)
    ensureEngine()
    local body = page(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "h1.item-page__title")
    if not el or el.text == "" then return nil end
    return string_clean(el.text)
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = page(bookUrl)
    if not body then return nil end
    local src = html_attr(body, 'meta[property="og:image"]', "content")
    if type(src) ~= "string" or src == "" then return nil end
    return src
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = page(bookUrl)
    if not body then return nil end
    -- Полный текст в .page__text .full-text; meta[name=description] обрезан
    -- многоточием, поэтому он только фолбэк.
    local el = html_select_first(body, ".page__text .full-text")
    local text = el and string_trim(html_text(el.html)) or nil
    if not text or text == "" then
        text = html_attr(body, 'meta[name="description"]', "content")
    end
    if type(text) ~= "string" then return nil end
    text = string_trim(text)
    if text == "" then return nil end
    return text
end

-- Статус — ссылка в списке: /zavershen/ «Завершён», /ongoing/ «Онгоинг».
function getBookStatus(bookUrl)
    ensureEngine()
    local body = page(bookUrl)
    if not body then return nil end
    for _, a in ipairs(html_select(body, LIST_SELECTOR .. " a")) do
        local href = a:attr("href") or ""
        if href:find("/zavershen/", 1, true) or href:find("/ongoing/", 1, true) then
            return META.status(a.text)
        end
    end
    return nil
end

-- Оценка сайта у гостя всегда 0, берём Shikimori из «Рейтинг: Shikimori: 8,28».
function getBookRating(bookUrl)
    ensureEngine()
    local body = page(bookUrl)
    if not body then return nil end
    local li = listValue(body, "Shikimori")
    if not li then return nil end
    local v = META.rating(string_trim(html_text(li.html)))
    if not v then return nil end
    return string.format("%.2f/10", v)
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = page(bookUrl)
    if not body then return {} end
    local li = listValue(body, "Жанр")
    if not li then return {} end
    return META.collectGenres(html_select(li.html, "a"))
end

-- ── Серии ──
local function bookBase(url)
    return url:match("^[^?#]+") or url
end

local function cvhPlayer(body)
    local el = html_select_first(body, "video-player[data-title-id]")
    if not el then return nil end
    local pub  = el:attr("data-publisher-id")
    local tid  = el:attr("data-title-id")
    local aggr = el:attr("data-aggregator")
    if not pub or not tid then return nil end
    return pub, tid, (aggr and aggr ~= "" and aggr or "mali")
end

local function playlistUrl(pub, tid, aggr)
    return CVH_API .. "/playlist?pub=" .. pub .. "&aggr=" .. aggr .. "&id=" .. tid .. "&inct=true"
end

-- { season, episode, vkId, voiceStudio, voiceType, vt }; фильмы идут без
-- season/episode — считаем их серией 1 сезона 1.
local function playlistItems(data)
    if type(data) ~= "table" or type(data.items) ~= "table" then return nil end
    local vt = type(data.vt) == "string" and data.vt or nil
    local out = {}
    for _, it in ipairs(data.items) do
        if type(it) == "table" and it.vkId ~= nil then
            local season  = tonumber(it.season) or 1
            local episode = tonumber(it.episode) or 1
            if season < 0 then season = 1 end
            if episode < 1 then episode = 1 end
            out[#out + 1] = {
                season      = season,
                episode     = episode,
                vkId        = it.vkId,
                voiceStudio = it.voiceStudio,
                voiceType   = it.voiceType,
                vt          = vt,
            }
        end
    end
    return out, data.isSerial
end

local function chapterUrl(base, season, episode, kodik)
    local url = base .. "?s=" .. season .. "&e=" .. episode
    if kodik then url = url .. "&k=" .. kodik end
    return url
end

local function sortedPairs(items)
    local pairs_, seen = {}, {}
    for _, it in ipairs(items) do
        local key = it.season .. ":" .. it.episode
        if not seen[key] then
            seen[key] = true
            pairs_[#pairs_ + 1] = { season = it.season, episode = it.episode }
        end
    end
    table.sort(pairs_, function(a, b)
        if a.season ~= b.season then return a.season < b.season end
        return a.episode < b.episode
    end)
    return pairs_
end

-- Kodik-разметка (та же, что в ru/animego_online.lua): .serial-seasons-box
-- option (value=сезон, data-serial-id/hash) + .series-options div.season-N
-- option (value=эпизод). Нужна только когда CVH-плеера на странице нет.
-- UNVERIFIED: verify-эпизод Kodik через ?season=&episode= отдаёт vInfo.id
-- эпизода (проверено на /serial/80035/...), но полный резолв в движке не гонялся.
local function kodikChapters(base, body)
    local iframe = html_attr(body, "iframe[data-src*='kodik']", "data-src")
    if type(iframe) ~= "string" or iframe == "" then return nil end
    local url = iframe:sub(1, 2) == "//" and ("https:" .. iframe) or iframe
    local kind, sid, hash = url:match("/(%a+)/(%d+)/([0-9a-f]+)")
    if not kind then return nil end
    if kind == "video" then
        return { { title = "Фильм", url = chapterUrl(base, 1, 1, kind .. "/" .. sid .. "/" .. hash) } }
    end
    if kind ~= "serial" then return nil end

    local kpage = page(url)
    if not kpage then return nil end

    local seasons, byKey = {}, {}
    for _, opt in ipairs(html_select(kpage, ".serial-seasons-box option")) do
        local key = opt:attr("value")
        if key and key ~= "" then
            local s = { id = opt:attr("data-serial-id") or sid, hash = opt:attr("data-serial-hash") or hash }
            seasons[#seasons + 1] = s
            byKey[key] = s
        end
    end

    local chapters, seen = {}, {}
    for _, block in ipairs(html_select(kpage, ".series-options div")) do
        local key = (block.class or ""):match("^season%-(%d+)$")
        if key then
            local season = byKey[key] or seasons[1] or { id = sid, hash = hash }
            for _, opt in ipairs(html_select(block.html, "option")) do
                local ep = opt:attr("value")
                local etitle = opt:attr("data-title")
                if ep and ep ~= "" and etitle and etitle ~= "" then
                    local ckey = key .. ":" .. ep
                    if not seen[ckey] then
                        seen[ckey] = true
                        chapters[#chapters + 1] = {
                            title  = etitle,
                            url    = chapterUrl(base, tonumber(key) or 1, tonumber(ep) or 1,
                                "serial/" .. season.id .. "/" .. season.hash),
                            volume = key,
                        }
                    end
                end
            end
        end
    end
    if #chapters == 0 then return nil end
    return chapters
end

function getChapterList(bookUrl)
    ensureEngine()
    local base = bookBase(bookUrl)
    local body = page(base)
    if not body then return {} end

    local pub, tid, aggr = cvhPlayer(body)
    if pub then
        local data = page(playlistUrl(pub, tid, aggr), { headers = CVH_HDR, timeout = CVH_TIMEOUT })
        local items, isSerial
        if data then
            local parsed = json_parse(data)
            items, isSerial = playlistItems(parsed)
        end
        if items and #items > 0 then
            local chapters = {}
            for _, p in ipairs(sortedPairs(items)) do
                local title = "Серия " .. tostring(p.episode)
                if isSerial == false then title = "Фильм" end
                chapters[#chapters + 1] = {
                    title  = title,
                    url    = chapterUrl(base, p.season, p.episode),
                    volume = tostring(p.season),
                }
            end
            return chapters
        end
        log_error("AnimeGO: CVH-плейлист пуст, пробую Kodik")
    end

    local chapters = kodikChapters(base, body)
    if not chapters then
        log_error("AnimeGO: на странице тайтла нет ни CVH, ни Kodik-плеера")
        return {}
    end
    return chapters
end

-- ── Потоки ──
-- Все озвучки серии — один http_get_batch; dedup через sources.push.
local function cvhStreams(base, episodeUrl)
    local body = page(base)
    if not body then return nil end
    local pub, tid, aggr = cvhPlayer(body)
    if not pub then return nil end
    local raw = page(playlistUrl(pub, tid, aggr), { headers = CVH_HDR, timeout = CVH_TIMEOUT })
    if not raw then return nil end
    local items = playlistItems(json_parse(raw))
    if not items then return nil end

    local season  = tonumber(episodeUrl:match("[?&]s=(%d+)")) or 1
    local episode = tonumber(episodeUrl:match("[?&]e=(%d+)")) or 1
    local matched = {}
    for _, it in ipairs(items) do
        if it.season == season and it.episode == episode then matched[#matched + 1] = it end
    end
    if #matched == 0 then
        log_error("AnimeGO: в CVH нет серии " .. tostring(season) .. ":" .. tostring(episode))
        return nil
    end

    local reqs = {}
    for i, it in ipairs(matched) do
        reqs[i] = { url = CVH.videoUrl(it.vkId, it.vt), headers = CVH_HDR, timeout = CVH_TIMEOUT }
    end
    local rs = http_get_batch(reqs, { timeout = BATCH_TIMEOUT })

    local sources, seen = {}, {}
    for i, it in ipairs(matched) do
        local ok, src = pcall(CVH.sourceFrom, it, rs[i])
        if ok and src then SOURCES.push(sources, seen, src) else
            log_error("AnimeGO: CVH vkId " .. tostring(it.vkId) .. " без hlsUrl")
        end
    end
    if #sources == 0 then return nil end
    return sources
end

local function kodikStreams(k, episodeUrl)
    local embed = KODIK_HOST .. "/" .. k .. "/720p"
    local season  = episodeUrl:match("[?&]s=(%d+)")
    local episode = episodeUrl:match("[?&]e=(%d+)")
    if season and episode then
        embed = embed .. "?season=" .. season .. "&episode=" .. episode
    end
    local rs = http_get_batch({ embed }, { timeout = BATCH_TIMEOUT })
    local pageR = rs[1]
    if type(pageR) ~= "table" or not pageR.success then
        log_error("AnimeGO: Kodik-страница недоступна")
        return nil
    end
    local dubbing = pageR.body:match('data%-translation%-title="([^"]+)"') or "Озвучка"
    local ok, list = pcall(KODIK.resolve, embed, dubbing, pageR)
    if not ok then
        log_error("AnimeGO: kodik: " .. tostring(list))
        return nil
    end
    if type(list) ~= "table" then return nil end

    local sources, seen = {}, {}
    for _, s in ipairs(list) do
        local mime
        if type(s.url) == "string" and not HLS.hasMediaExt(s.url) then mime = "hls" end
        SOURCES.push(sources, seen, { url = s.url, quality = s.quality, mime = mime })
    end
    if #sources == 0 then return nil end
    return sources
end

function getVideoList(episodeUrl)
    ensureEngine()
    local base = bookBase(episodeUrl)
    local k = episodeUrl:match("[?&]k=([^&]+)")
    if k then return kodikStreams(k, episodeUrl) end
    return cvhStreams(base, episodeUrl)
end
