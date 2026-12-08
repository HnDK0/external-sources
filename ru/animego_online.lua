-- AnimeGO — видео-плагин NoveLA (content_type = "video")
-- Сайт: https://animego.online (главная редиректит на /main-animego-15; схема
-- URL DLE: книга = /<id>-<slug>.html).
-- Каталог: /anime/page/<N>/ — 24 карточки (247 страниц на 2026-12-09).
-- Фильтры — один путь-сегмент за раз: /tv-series/, /movie/, /anime/<год>/,
-- /<жанр>/ (жанры — корневые слаги из меню каталога, verify 2026-12-09);
-- пагинация таксономии — <path>/page/<N>/.
-- Поиск: стр. 1 — GET /?do=search&subaction=search&story=<q>, дальше путь
-- /search/page/<N>/?q=<q> (замерено 2026-12-09: страницы не пересекаются,
-- стр. 1 отдаёт 24 карточки, последняя — 4, поэтому hasNext не по #items).
-- hasNext везде — наличие ссылки на <N+1> в #pagination.
-- Плееры тайтла: JSON /engine/ajax/controller.php?mod=player&id=<id>&slot=<n>
-- (Referer страницы книги обязателен — без него 404, замерено 2026-12-08).
-- Серии: Kodik-iframe (единственный рабочий источник; Alloha-embed этого сайта
-- отдаёт 404 — см. SKIP_HOSTS). Разметка Kodik: .serial-seasons-box option
-- (value=сезон, data-serial-id/hash) + .series-options div.season-<N> option
-- (value=эпизод). Ссылка эпизода — <bookUrl>?k=<kind>/<id>/<hash>&season=&episode=.

content_type = "video"
id           = "animego_online"
name         = "AnimeGO (online)"
version      = "1.0.0"
baseUrl      = "https://animego.online"
language     = "ru"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/animego_online.png"

-- ── GUARD: старые сборки приложения без require_lib ──
-- Top-level обязан загрузиться без новых API (иначе плагин молча исчезает из
-- списка источников), поэтому либы грузятся через pcall, а ошибка поднимается
-- из публичных функций. show_error в проде асинхронный (возвращает NIL),
-- поэтому сразу после него идёт error(..., 0).
local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(name)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, name)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local URLS    = tryLib("urls")
local FETCH   = tryLib("fetch")
local META    = tryLib("meta")
local SOURCES = tryLib("sources")
local HLS     = tryLib("hls")
local CATALOG = tryLib("catalog")
local KODIK   = tryLib("kodik")

local function ensureEngine()
    local missing = {}
    local libs = {
        { "urls", URLS }, { "fetch", FETCH }, { "meta", META },
        { "sources", SOURCES }, { "hls", HLS }, { "catalog", CATALOG },
        { "kodik", KODIK },
    }
    if not HAS_LIBS then missing[#missing + 1] = "require_lib" end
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

-- Kodik-хост из src плеера сайта (замерено 2026-12-08: все сэмплы слотов —
-- kodikplayer.com). Хост вынесен в константу, потому что ссылка эпизода
-- хранит только путь Kodik; смена зеркала — правка одной строки.
-- UNVERIFIED: зеркало Kodik захардкожено (11 сэмплов дали только это). Тайтлы,
-- где единственный плеер — Alloha, не откроются: Alloha отдаёт 404 с нашего IP.
local KODIK_HOST = "https://kodikplayer.com"
local CATALOG_TMPL = "/anime/page/{n}/"

-- Таксономии каталога: один сегмент пути = один фильтр (2026-12-09 все
-- отдают по 24 карточки и пагинацию <path>/page/2/).
local TYPE_OPTIONS = {
    { value = "",          label = "Все" },
    { value = "tv-series", label = "TV Сериал" },
    { value = "movie",     label = "Фильм" },
    { value = "ova",       label = "OVA" },
    { value = "ona",       label = "ONA" },
    { value = "special",   label = "Спешл" },
}

-- Жанры — корневые слаги (ссылки на страницах тайтлов: /adventure/, /mecha/;
-- /genre/<slug>/ на сайте нет — 404). Список собран со страниц тайтлов и меню
-- каталога, каждый слаг проверен 2026-12-09: 200 (часть — 301 на <slug>-aNN/ с
-- тем же содержимым) + 24 карточки. /suspense/ отдаёт тот же список, что
-- /thriller/, поэтому его нет.
local GENRE_OPTIONS = {
    { value = "",             label = "Все" },
    { value = "action",       label = "Экшен" },
    { value = "adventure",    label = "Приключения" },
    { value = "comedy",       label = "Комедия" },
    { value = "detective",    label = "Детектив" },
    { value = "drama",        label = "Драма" },
    { value = "ecchi",        label = "Этти" },
    { value = "fantasy",      label = "Фэнтези" },
    { value = "game",         label = "Игры" },
    { value = "harem",        label = "Гарем" },
    { value = "historical",   label = "Исторический" },
    { value = "horror",       label = "Ужасы" },
    { value = "isekai",       label = "Исекай" },
    { value = "loli",         label = "Лоли" },
    { value = "magic",        label = "Магия" },
    { value = "mahou-shoujo", label = "Махо-сёдзё" },
    { value = "mecha",        label = "Меха" },
    { value = "military",     label = "Военное" },
    { value = "music",        label = "Музыка" },
    { value = "mystery",      label = "Мистика" },
    { value = "parody",       label = "Пародия" },
    { value = "psychological", label = "Психологическое" },
    { value = "reincarnation", label = "Реинкарнация" },
    { value = "romance",      label = "Романтика" },
    { value = "school",       label = "Школа" },
    { value = "sci-fi",       label = "Фантастика" },
    { value = "slice-of-life", label = "Повседневность" },
    { value = "sports",       label = "Спорт" },
    { value = "super-power",  label = "Супер сила" },
    { value = "supernatural", label = "Сверхъестественное" },
    { value = "survival",     label = "Выживание" },
    { value = "thriller",     label = "Триллер" },
    { value = "zombies",      label = "Зомби" },
}

-- Годы с карточками: проверены все 1958–2026 (2026-12-09); пустые —
-- 1950–1957, 1959, 1962, 1964, 1965. 1966–2026 идёт подряд, старше — точечно.
local YEAR_TOP = 2026
local YEAR_CONTIGUOUS_FROM = 1966
local YEAR_EXTRAS = { "1963", "1961", "1960", "1958" }

-- Мёртвые embed-хосты: проверка до сети, чтобы серия не висела на них.
local SKIP_HOSTS = {
    -- Alloha-embed сайта (absciss.thealloha.club) отвечает 404 на GET с
    -- Referer и без него, с Cookie и без (замерено 2026-12-08). libs/hosters/alloha
    -- теперь берёт API-origin из embed-URL, но резолвить нечего — хост мёртв.
    -- Поток берём из Kodik.
    { pattern = "thealloha", reason = "Alloha-embed отдаёт 404 (замерено 2026-12-08), поток только из Kodik" },
    { pattern = "youtube",   reason = "трейлер, а не медиа эпизода" },
}

local STATUS_LABELS = {
    ongoing  = "Онгоинг",
    released = "Вышел",
    announce = "Анонс",
}

local function skipReason(url)
    local low = url:lower()
    for _, h in ipairs(SKIP_HOSTS) do
        if low:find(h.pattern) then return h.reason end
    end
    return nil
end

-- bookUrl может прийти со служебной строкой запроса (?k=…, ?season=…).
local function bookBase(url)
    return url:match("^[^?#]+") or url
end

local function fetchBook(bookUrl)
    return FETCH.page(bookBase(bookUrl))
end

-- ── Каталог ──
-- Карточка: a.poster-item.grid-item → .animego-online-poster-item__title,
-- img в .animego-online-poster-item__img, рейтинг в …--rating (текст "9.2").
-- Главная сетка — прямые дети #dle-content; слайдеры «Популярные за год» лежат
-- глубже и на таксономиях дают лишние карточки (36 вместо 24).
local function parseCards(html)
    local items = {}
    for _, card in ipairs(html_select(html, "#dle-content > a.poster-item")) do
        local href = card:attr("href")
        local titleEl = html_select_first(card.html, ".animego-online-poster-item__title")
        if type(href) == "string" and href ~= "" and titleEl and titleEl.text ~= "" then
            local img = html_select_first(card.html, ".animego-online-poster-item__img img")
            local ratingEl = html_select_first(card.html, ".animego-online-poster-item__rating")
            local rating
            if ratingEl then
                local v = META.rating(ratingEl.text)
                -- голое число > 5 приложение не покажет без шкалы
                if v then rating = string.format("%.1f/10", v) end
            end
            items[#items + 1] = {
                title  = string_trim(titleEl.text),
                url    = URLS.absUrl(baseUrl, href),
                cover  = img and URLS.absUrl(baseUrl, img:attr("src")) or nil,
                rating = rating,
            }
        end
    end
    return items
end

-- hasNext — по ссылке на следующую страницу в #pagination: размер страницы
-- непостоянен (поиск 24 → 4 на последней, таксономии 24–36), так что #items
-- не годится. За последней страницей сайт отдаёт 200 + пустую сетку.
local function hasNextPage(body, index)
    local pag = html_select_first(body, "#pagination")
    if not pag then return false end
    return (pag.html or ""):find("page/" .. (index + 2) .. "/", 1, true) ~= nil
end

local function fetchList(url, index)
    local r = http_get(url)
    if not r.success then
        log_error("AnimeGO: catalog HTTP " .. tostring(r.code))
        return { items = {}, hasNext = false }
    end
    return { items = parseCards(r.body), hasNext = hasNextPage(r.body, index) }
end

function getCatalogList(index)
    ensureEngine()
    return fetchList(baseUrl .. CATALOG.pageUrl(CATALOG_TMPL, index), index)
end

function getCatalogSearch(index, query)
    ensureEngine()
    local q = url_encode(query)
    -- Стр. 1 — старый GET-адрес выдачи, дальше — путь /search/page/N/?q=…
    -- (его же сайт даёт ссылками пагинации). Первая страница обеих схем
    -- совпадает по составу, страницы 2+ не пересекаются (замерено 2026-12-09).
    local url
    if index > 0 then
        url = baseUrl .. "/search/page/" .. (index + 1) .. "/?q=" .. q
    else
        url = baseUrl .. "/?do=search&subaction=search&story=" .. q
    end
    return fetchList(url, index)
end

-- ── Фильтры каталога ──
-- Сайт умеет только один путь-сегмент за раз (жанр+год без POST-фильтра
-- DLE не комбинируются), поэтому берём первый непустой фильтр по порядку.
local FILTER_ORDER = { "type", "year", "genre" }

-- Значение select приходит строкой; таблицу терпим на случай ручного вызова.
-- Разрешены только символы пути: значение подставляется в URL.
local function filterValue(filters, key)
    if type(filters) ~= "table" then return nil end
    local v = filters[key]
    if type(v) == "table" then v = v[1] end
    if type(v) ~= "string" or not v:match("^[%w%-]+$") then return nil end
    return v
end

-- Годы: замеренный список + меню архива /anime/ (добавляет годы новее
-- YEAR_TOP, когда сайт переезжает на следующий).
local function yearOptions()
    local years, seen = {}, {}
    local function add(y)
        if not seen[y] then
            seen[y] = true
            years[#years + 1] = y
        end
    end
    for y = YEAR_TOP, YEAR_CONTIGUOUS_FROM, -1 do add(tostring(y)) end
    for _, y in ipairs(YEAR_EXTRAS) do add(y) end
    local r = http_get(baseUrl .. "/anime/")
    if r.success then
        for y in r.body:gmatch("/anime/(%d%d%d%d)/") do add(y) end
    end
    table.sort(years, function(a, b) return a > b end)
    local options = { { value = "", label = "Все" } }
    for _, y in ipairs(years) do options[#options + 1] = { value = y, label = y } end
    return options
end

function getFilterList()
    ensureEngine()
    return {
        { type = "select", key = "type",  label = "Тип",  defaultValue = "", options = TYPE_OPTIONS },
        { type = "select", key = "year",  label = "Год",  defaultValue = "", options = yearOptions() },
        { type = "select", key = "genre", label = "Жанр", defaultValue = "", options = GENRE_OPTIONS },
    }
end

function getCatalogFiltered(index, filters)
    ensureEngine()
    local url
    for _, key in ipairs(FILTER_ORDER) do
        local v = filterValue(filters, key)
        if v then
            url = baseUrl .. (key == "year" and "/anime/" .. v .. "/" or "/" .. v .. "/")
            if index > 0 then url = url .. "page/" .. (index + 1) .. "/" end
            break
        end
    end
    -- Ничего не выбрано → обычный каталог.
    return fetchList(url or baseUrl .. CATALOG.pageUrl(CATALOG_TMPL, index), index)
end

-- ── Тайтл ──
function getBookTitle(bookUrl)
    ensureEngine()
    local body = fetchBook(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "h1")
    if not el or el.text == "" then return nil end
    return string_clean(el.text)
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = fetchBook(bookUrl)
    if not body then return nil end
    local img = html_select_first(body, ".animego-online-page__poster img")
    if not img then return nil end
    local src = img:attr("src")
    if type(src) ~= "string" or src == "" then return nil end
    return URLS.absUrl(baseUrl, src)
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = fetchBook(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".animego-online-page__text")
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    if text == "" then return nil end
    return text
end

-- Статус — класс бейджа на постере: "…__label ongoing" → "Онгоинг".
function getBookStatus(bookUrl)
    ensureEngine()
    local body = fetchBook(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".animego-online-poster-item__label")
    if not el then return nil end
    local key = (el.class or ""):match("__label%s+([%a]+)")
    return key and STATUS_LABELS[key] or nil
end

-- На странице два рейтинга: Shikimori и AnimeGO; берём оценку сайта
-- (.page__rating-item--audience div = "9.2").
function getBookRating(bookUrl)
    ensureEngine()
    local body = fetchBook(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".page__rating-item--audience div")
    if not el then return nil end
    local v = META.rating(el.text)
    if not v then return nil end
    return string.format("%.1f/10", v)
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = fetchBook(bookUrl)
    if not body then return {} end
    return META.collectGenres(
        html_select(body, ".animego-online-page__details-list--genre a"))
end

-- ── Серии ──
local function animeId(body)
    return html_attr(body, ".animego-online-page__player", "data-player-anime-id")
end

-- Индекс слота Kodik: в разметке бывает 2–3 слота (Alloha/Kodik/трейлер),
-- порядок у тайтлов разный, поэтому ищем по data-player-title.
local function kodikSlot(body)
    for _, el in ipairs(html_select(body, "[data-player-slot]")) do
        local t = (el:attr("data-player-title") or ""):lower()
        if t:find("kodik", 1, true) then return el:attr("data-player-slot") end
    end
    return nil
end

-- src плеера из JSON controller.php. Referer книги обязателен: без него
-- контроллер отвечает 404 (замерено 2026-12-08), поэтому не убирать.
local function playerSrc(bookUrl, id, slot)
    local url = baseUrl .. "/engine/ajax/controller.php?mod=player&id=" ..
        id .. "&slot=" .. slot
    local body = FETCH.page(url, { headers = { ["Referer"] = bookBase(bookUrl) } })
    if not body then
        log_error("AnimeGO: player slot " .. tostring(slot) .. " недоступен")
        return nil
    end
    local data = json_parse(body)
    local d = data and data.data
    if type(d) ~= "table" or type(d.src) ~= "string" or d.src == "" then return nil end
    return d.src
end

-- Ссылка эпизода несёт путь Kodik (kind/id/hash) + сезон/эпизод, поэтому
-- getVideoList обходится одним запросом страницы плеера.
local function episodeUrl(bookUrl, kind, id, hash, season, episode)
    local url = bookUrl .. "?k=" .. kind .. "/" .. id .. "/" .. hash
    if season then
        url = url .. "&season=" .. season .. "&episode=" .. tostring(episode)
    end
    return url
end

function getChapterList(bookUrl)
    ensureEngine()
    local base = bookBase(bookUrl)
    local body = FETCH.page(base)
    if not body then return {} end
    local id, slot = animeId(body), kodikSlot(body)
    if not id or not slot then
        log_error("AnimeGO: на странице тайтла нет слота Kodik")
        return {}
    end
    local src = playerSrc(bookUrl, id, slot)
    if not src then return {} end
    local kind, sid, shash = src:match("/(%a+)/(%d+)/([0-9a-f]+)")
    if kind ~= "serial" and kind ~= "video" then
        log_error("AnimeGO: не разобрал Kodik-src " .. src)
        return {}
    end

    -- Фильм (/video/): один эпизод, страница плеера без сезона.
    if kind == "video" then
        return { { title = "Фильм", url = episodeUrl(bookUrl, kind, sid, shash) } }
    end

    local page = FETCH.page(src)
    if not page then return {} end

    -- Сезоны: опция сезона хранит свой serial-id/hash. У мультипереводных
    -- тайтлов блок «Спешлы» — вообще другой serial, поэтому id берём из опции.
    local seasons, seasonByKey = {}, {}
    for _, opt in ipairs(html_select(page, ".serial-seasons-box option")) do
        local key = opt:attr("value")
        if key and key ~= "" then
            local s = {
                sid   = opt:attr("data-serial-id") or sid,
                hash  = opt:attr("data-serial-hash") or shash,
                title = opt:attr("data-title") or "",
            }
            seasons[#seasons + 1] = s
            seasonByKey[key] = s
        end
    end

    local chapters, seen = {}, {}
    for _, block in ipairs(html_select(page, ".series-options div")) do
        local key = (block.class or ""):match("^season%-(%d+)$")
        if key then
            local season = seasonByKey[key] or { sid = sid, hash = shash, title = "" }
            for _, opt in ipairs(html_select(block.html, "option")) do
                local ep = opt:attr("value")
                local etitle = opt:attr("data-title")
                if ep and ep ~= "" and etitle and etitle ~= "" then
                    local url = episodeUrl(bookUrl, "serial", season.sid, season.hash, key, ep)
                    if not seen[url] then
                        seen[url] = true
                        local title = etitle
                        if #seasons > 1 and season.title ~= "" then
                            title = season.title .. " · " .. etitle
                        end
                        chapters[#chapters + 1] = { title = title, url = url }
                    end
                end
            end
        end
    end

    -- /serial/ без разметки сезонов — единственный ролик в плеере.
    if #chapters == 0 then
        return { { title = "Серия 1", url = episodeUrl(bookUrl, kind, sid, shash) } }
    end
    return chapters
end

function getVideoList(episodeUrl)
    ensureEngine()
    local k = episodeUrl:match("[?&]k=([^&]+)")
    if not k then
        log_error("AnimeGO: в ссылке эпизода нет Kodik-пути")
        return nil
    end
    local embed = KODIK_HOST .. "/" .. k .. "/720p"
    local season, episode = episodeUrl:match("[?&]season=(%d+)"),
        episodeUrl:match("[?&]episode=(%d+)")
    if season and episode then
        embed = embed .. "?season=" .. season .. "&episode=" .. episode
    end

    local reason = skipReason(embed)
    if reason then
        log_error("AnimeGO: пропущен " .. embed .. ": " .. reason)
        return nil
    end

    -- Один батч на все embed-кандидаты серии (сейчас он один — Kodik;
    -- другие хосты сайта в SKIP_HOSTS).
    local responses = http_get_batch({ embed }, { timeout = 8000 })
    local page = responses[1]
    local body = type(page) == "table" and page.body or nil
    if type(body) ~= "string" or body == "" then
        log_error("AnimeGO: страница плеера недоступна")
        return nil
    end

    -- Озвучка для подписи качества: имя выбранного перевода в Kodik.
    local dubbing = body:match('data%-translation%-title="([^"]+)"') or "Озвучка"

    local ok, list = pcall(KODIK.resolve, embed, dubbing, page)
    if not ok then
        log_error("AnimeGO: kodik: " .. tostring(list))
        return nil
    end
    if type(list) ~= "table" then return nil end

    local sources, seen = {}, {}
    for _, s in ipairs(list) do
        local mime
        if not HLS.hasMediaExt(s.url) then mime = "hls" end
        SOURCES.push(sources, seen, {
            url     = s.url,
            quality = s.quality,
            mime    = mime,
            headers = { ["Referer"] = embed },
        })
    end
    if #sources == 0 then return nil end
    return sources
end
