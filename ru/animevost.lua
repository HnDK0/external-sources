-- AnimeVost — видео-плагин NoveLA (content_type = "video")
-- Сайт: https://animevost.org (DataLife Engine, серверный HTML).
-- Каталог: /page/N/ (10 карточек). Поиск: POST /index.php?do=search.
-- Серии: JSON `var data = {"1 серия":"<kod>"}` в <script> страницы тайтла.
-- Плеер: /frame5.php?play=<kod> — прямые mp4 (miskuzi.link / trn.su), HLS на
-- сайте нет (проверено grep по ответам плеера: ни одного .m3u8).

content_type = "video"
id          = "animevost"
name        = "AnimeVost"
version     = "1.0.0"
baseUrl     = "https://animevost.org"
language    = "ru"
icon        = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/animevost.png"

-- ── GUARD: старые сборки без require_lib/либ ──
-- Top-level обязан загрузиться без новых API (иначе плагин молча исчезает из
-- списка источников): либы грузятся через pcall, ошибка поднимается из
-- публичных функций. show_error в проде асинхронный, поэтому error идёт сразу
-- после него.
local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(name)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, name)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local URLS    = tryLib("urls")     -- absUrl
local FETCH   = tryLib("fetch")    -- один запрос на страницу книги
local SOURCES = tryLib("sources")  -- дедуп потоков по url

local function ensureEngine()
    local missing = {}
    if not HAS_LIBS then missing[#missing + 1] = "require_lib" end
    if URLS == nil then missing[#missing + 1] = "urls" end
    if FETCH == nil then missing[#missing + 1] = "fetch" end
    if SOURCES == nil then missing[#missing + 1] = "sources" end
    if #missing > 0 then
        show_error("Please update NoveLA",
            "This plugin needs new functions or libraries (" .. table.concat(missing, ", ") ..
            "). Please update the application to the latest version." ..
            (libErr and (" " .. libErr) or ""))
        error("A newer version of the application is required: " .. table.concat(missing, ","), 0)
    end
end

local PER_PAGE = 10  -- карточек на странице каталога и поиска (замерено: p1=10, p361=5)

-- ── Каталог ──

-- Каталог — это главная с пагинацией /page/N/ (1-based); за концом (362)
-- карточек нет, поэтому hasNext по числу items.
local function catalogPage(index)
    return baseUrl .. "/page/" .. ((index or 0) + 1) .. "/"
end

-- Рейтинг DLE: <li class="current-rating" style="width:60%"> = 3 из 5.
local function ratingText(html)
    local style = html_attr(html, ".current-rating", "style")
    local width = style and style:match("(%d+)")
    if not width then return nil end
    local value = tonumber(width) / 20
    if not value or value <= 0 then return nil end
    return string.format("%.1f/5", value)
end

local function parseCards(body)
    local items = {}
    if type(body) ~= "string" or body == "" then return items end
    for _, card in ipairs(html_select(body, ".shortstory")) do
        local link = html_select_first(card.html, ".shortstoryHead h2 a")
        if link and link.href ~= "" then
            local src = html_attr(card.html, "img.imgRadius", "src")
            local cover = nil
            if src ~= "" then cover = URLS.absUrl(baseUrl, src) end
            items[#items + 1] = {
                title = string_clean(link.text),
                url   = URLS.absUrl(baseUrl, link.href),
                cover = cover,
                rating = ratingText(card.html),
            }
        end
    end
    return items
end

function getCatalogList(index)
    ensureEngine()
    local items = parseCards(FETCH.page(catalogPage(index)))
    return { items = items, hasNext = #items > 0 }
end

-- Поиск DLE: POST с search_start = номер страницы (1-based) и
-- result_from = (page-1)*10+1; GET отдаёт ту же форму без результатов.
-- Замерено 2026-12-09 по «наруто»: 10 / 10 / 4 / 0 карточек на стр. 1-4
-- (перекрытий между страницами нет) — последняя страница неполная, поэтому
-- hasNext по PER_PAGE не делает лишнего запроса на пустую страницу.
function getCatalogSearch(index, query)
    ensureEngine()
    local page = (index or 0) + 1
    local r = http_post(baseUrl .. "/index.php?do=search",
        "do=search&subaction=search&story=" .. url_encode(query) ..
        "&search_start=" .. page .. "&result_from=" .. ((page - 1) * PER_PAGE + 1) ..
        "&full_search=0")
    if not r.success then return { items = {}, hasNext = false } end
    local items = parseCards(r.body)
    return { items = items, hasNext = #items >= PER_PAGE }
end

-- ── Фильтры ──
-- Сайт фильтрует одним taxonomy-сегментом: /zhanr/<slug>/ (жанр),
-- /tip/<slug>/ (тип) и /ongoing/ (статус). Выдача — та же вёрстка .shortstory,
-- пагинация та же /page/N/ (замерено 2026-12-09: /zhanr/komediya/ = 10 карточек,
-- /zhanr/komediya/page/2/ — другие 10, /zhanr/komediya/page/165/ — пусто).
-- Списки ниже — из меню сайта, за вычетом двух пустых таксономий:
-- /zhanr/voyna/ отдаёт пустой #dle-content, /zhanr/senen-ay/ — 404
-- (замерено 2026-12-09), поэтому в опции они не попали.
local FILTER_ORDER = { "genre", "type", "status" }
local FILTER_BASES = { genre = "/zhanr/", type = "/tip/", status = "/" }

local GENRE_OPTIONS = {
    { value = "",                    label = "Все жанры" },
    { value = "boyevyye-iskusstva",  label = "Боевые искусства" },
    { value = "detektiv",            label = "Детектив" },
    { value = "drama",               label = "Драма" },
    { value = "istoriya",            label = "История" },
    { value = "komediya",            label = "Комедия" },
    { value = "makho-sedze",         label = "Махо-сёдзё" },
    { value = "mekha",               label = "Меха" },
    { value = "mistika",             label = "Мистика" },
    { value = "muzykalnyy",          label = "Музыкальный" },
    { value = "parodiya",            label = "Пародия" },
    { value = "povsednevnost",       label = "Повседневность" },
    { value = "priklyucheniya",      label = "Приключения" },
    { value = "romantika",           label = "Романтика" },
    { value = "samurai",             label = "Самураи" },
    { value = "sedze",               label = "Сёдзё" },
    { value = "sedze-ay",            label = "Сёдзё-ай" },
    { value = "senen",               label = "Сёнэн" },
    { value = "skazka",              label = "Сказка" },
    { value = "sport",               label = "Спорт" },
    { value = "triller",             label = "Триллер" },
    { value = "uzhasy",              label = "Ужасы" },
    { value = "fantastika",          label = "Фантастика" },
    { value = "fentezi",             label = "Фэнтези" },
    { value = "shkola",              label = "Школа" },
    { value = "etti",                label = "Этти" },
}

local TYPE_OPTIONS = {
    { value = "",                     label = "Все типы" },
    { value = "tv",                   label = "ТВ" },
    { value = "tv-speshl",            label = "ТВ-спэшл" },
    { value = "ova",                  label = "OVA" },
    { value = "ona",                  label = "ONA" },
    { value = "polnometrazhnyy-film", label = "Полнометражный фильм" },
    { value = "korotkometrazhnyy-film", label = "Короткометражный фильм" },
    { value = "dunkhua",              label = "Дунхуа" },
}

-- Статус сайта — только онгоинг отдельной таксономией (/completed/ = 404);
-- остальное живёт в общем каталоге.
local STATUS_OPTIONS = {
    { value = "",        label = "Все" },
    { value = "ongoing", label = "Онгоинги" },
}

-- ── Сортировка ──
-- Форма «Сортировать статьи по:» (name="news_set_sort", method="post", без
-- action) шлёт dlenewssortby + dledirection и set_new_sort/set_direction_sort с
-- именем cookie: dle_sort_main на главной, dle_sort_cat на таксономиях.
-- GET-параметры порядок не меняют. Замерено curl 2026-12-09: POST
-- rating/desc на / даёт первым «Ван Пис» (по умолчанию — «Вечная воля»),
-- порядок держится на /page/2/ и на /zhanr/<slug>/page/2/; состояние лежит в
-- PHP-сессии (PHPSESSID), отдельных cookie сайт не ставит. main и cat —
-- раздельные состояния: POST по жанру на главную не влияет (и наоборот).
-- Referer/Origin не нужны (POST без них меняет порядок).
local SORT_OPTIONS = {
    { value = "",               label = "По умолчанию" },
    { value = "date:asc",       label = "дате" },
    { value = "rating:desc",    label = "популярности" },
    { value = "news_read:desc", label = "посещаемости" },
    { value = "comm_num:desc",  label = "комментариям" },
    { value = "title:desc",     label = "алфавиту" },
}

-- Применённый порядок по контексту ("main"/"cat"): пока значение то же,
-- повторный POST не нужен.
local SORT_APPLIED = {}

-- POST формы сортировки на базовый путь -> тело ответа (это уже стр. 1) или nil.
local function postSort(base, ctx, sortValue)
    local field, dir = sortValue:match("^([%w_]+):(%a+)$")
    if not field then return nil end
    local r = http_post(base, "dlenewssortby=" .. field .. "&dledirection=" .. dir ..
        "&set_new_sort=dle_sort_" .. ctx .. "&set_direction_sort=dle_direction_" .. ctx)
    if not r.success then
        log_error("AnimeVost: порядок " .. sortValue .. " не применён (HTTP " .. tostring(r.code) .. ")")
        return nil
    end
    SORT_APPLIED[ctx] = sortValue
    return r.body
end

function getFilterList()
    ensureEngine()
    return {
        { type = "select", key = "genre",  label = "Жанр",       defaultValue = "", options = GENRE_OPTIONS },
        { type = "select", key = "type",   label = "Тип",        defaultValue = "", options = TYPE_OPTIONS },
        { type = "select", key = "status", label = "Статус",     defaultValue = "", options = STATUS_OPTIONS },
        { type = "select", key = "sort",   label = "Сортировка", defaultValue = "", options = SORT_OPTIONS },
    }
end

-- Таксономия листается /page/N/, как и каталог; стр. 1 — без сегмента.
local function taxonomyPage(path, index)
    local page = (index or 0) + 1
    if page <= 1 then return baseUrl .. path end
    return baseUrl .. path .. "page/" .. page .. "/"
end

function getCatalogFiltered(index, filters)
    ensureEngine()
    -- Сайт умеет только один taxonomy-сегмент за раз (комбинаций в ссылках
    -- нет): берём первый выбранный — как ar/anime4up.lua. Сортировка
    -- накладывается на него, а не конкурирует.
    local path
    for _, key in ipairs(FILTER_ORDER) do
        local v = filters and filters[key]
        if type(v) == "string" and v ~= "" then
            path = FILTER_BASES[key] .. v .. "/"
            break
        end
    end
    local url = path and taxonomyPage(path, index) or catalogPage(index)
    -- Порядок хранится в PHP-сессии и для /page/N/ отдельно не задаётся,
    -- поэтому POST всегда идёт на базовый путь страницы 1.
    local base = baseUrl .. (path or "/")
    local ctx = path and "cat" or "main"
    local sortValue = filters and filters.sort
    if type(sortValue) ~= "string" then sortValue = "" end

    if sortValue ~= "" then
        -- Мимо FETCH: его кэш помнит URL, а тело того же URL зависит от
        -- выбранного порядка (после смены сорта отдал бы старую выдачу).
        local body
        if SORT_APPLIED[ctx] ~= sortValue then
            body = postSort(base, ctx, sortValue)
            -- Ответ POST — уже страница 1; для index > 0 нужна /page/N/.
            if (index or 0) > 0 then body = nil end
        end
        if body == nil then
            local r = http_get(url)
            if not r.success then
                log_error("AnimeVost: страница фильтра недоступна (HTTP " .. tostring(r.code) .. ")")
                return { items = {}, hasNext = false }
            end
            body = r.body
        end
        local items = parseCards(body)
        -- hasNext по PER_PAGE: taxonomy-выдача тоже по 10 карточек, поэтому
        -- неполная последняя страница закрывает пагинацию без лишнего запроса.
        return { items = items, hasNext = #items >= PER_PAGE }
    end

    -- Порядок, выставленный в этой сессии, сервер применяет и без фильтра,
    -- поэтому при возврате к «По умолчанию» снимаем его дефолтом сайта
    -- (POST date/desc; проверено — выдаёт порядок как в чистой сессии).
    if SORT_APPLIED[ctx] then
        if postSort(base, ctx, "date:desc") then SORT_APPLIED[ctx] = nil end
    end
    local items = parseCards(FETCH.page(url))
    return { items = items, hasNext = #items >= PER_PAGE }
end

-- ── Страница тайтла ──

local function bookBody(bookUrl)
    return FETCH.page(bookUrl)
end

function getBookTitle(bookUrl)
    ensureEngine()
    local el = html_select_first(bookBody(bookUrl) or "", ".shortstoryHead h1")
    if not el then return nil end
    local title = string_clean(el.text)
    if title == "" then return nil end
    return title
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local src = html_attr(bookBody(bookUrl) or "", "img.imgRadius", "src")
    if type(src) ~= "string" or src == "" then return nil end
    return URLS.absUrl(baseUrl, src)
end

function getBookDescription(bookUrl)
    ensureEngine()
    local el = html_select_first(bookBody(bookUrl) or "", 'span[itemprop="description"]')
    if not el then return nil end
    local text = string_trim(el.text)
    if text == "" then return nil end
    return text
end

function getBookGenres(bookUrl)
    ensureEngine()
    local raw = (bookBody(bookUrl) or ""):match("Жанр:%s*</strong>([^<]+)")
    local genres = {}
    if not raw then return genres end
    for part in raw:gmatch("[^,]+") do
        local g = string_trim(part)
        if g ~= "" then genres[#genres + 1] = g end
    end
    return genres
end

-- Сайт не показывает статус отдельным полем: онгоинг — это категория
-- /ongoing/ в блоке «Категории». Отсутствие категории трактуем как «Завершён».
-- UNVERIFIED: это интерпретация, а не поле ответа; на живых тайтлах встречался
-- только «Онгоинг».
function getBookStatus(bookUrl)
    ensureEngine()
    local futer = html_select_first(bookBody(bookUrl) or "", ".shortstoryFuter")
    if not futer then return nil end
    if futer.html:find("/ongoing/", 1, true) then return "Онгоинг" end
    return "Завершён"
end

function getBookRating(bookUrl)
    ensureEngine()
    return ratingText(bookBody(bookUrl) or "")
end

-- «8 декабрь 2026» → 2026-12-08. Месяц сравнивается по префиксу: сайт пишет
-- именительный падеж («декабрь»), встречается и родительный («декабря»).
local RU_MONTHS = {
    { "январ", 1 }, { "феврал", 2 }, { "мар", 3 }, { "апрел", 4 }, { "ма", 5 },
    { "июн", 6 }, { "июл", 7 }, { "август", 8 }, { "сентябр", 9 },
    { "октябр", 10 }, { "ноябр", 11 }, { "декабр", 12 },
}

local function isoDate(value)
    if type(value) ~= "string" then return nil end
    local day, word, year = value:match("(%d%d?)%s+(%S+)%s+(%d%d%d%d)")
    if not day then return nil end
    local low = word:lower()
    for _, pair in ipairs(RU_MONTHS) do
        if low:find(pair[1], 1, true) then
            return string.format("%s-%02d-%02d", year, pair[2], tonumber(day))
        end
    end
    return nil
end

function getBookLastUpdate(bookUrl)
    ensureEngine()
    local el = html_select_first(bookBody(bookUrl) or "", ".staticInfoLeftData")
    if not el then return nil end
    return isoDate(el.text)
end

-- ── Серии ──

-- Список серий зашит в страницу книги: var data = {"1 серия":"338031578",…}.
-- Порядок как в JSON (сайт пишет по возрастанию); у фильмов ключи «Фильм»/«ОВА»
-- без номера, поэтому сортировка по номеру не делается — она бы их потеряла.
-- Разбор через gmatch, а не json_parse: сайт оставляет хвостовую запятую.
local function episodeEntries(body)
    local data = body:match("var data%s*=%s*(%b{})")
    if not data then return {} end
    local entries = {}
    for title, kod in data:gmatch('"([^"]+)"%s*:%s*"(.-)"') do
        if kod:match("^%d+$") then
            entries[#entries + 1] = { title = string_clean(title), kod = kod }
        end
    end
    return entries
end

-- url серии = страница книги + ?ep=<kod>: kod нужен getVideoList, сама страница
-- по этому URL остаётся валидной (query DLE игнорирует).
function getChapterList(bookUrl)
    ensureEngine()
    local body = bookBody(bookUrl)
    if not body then return {} end
    local chapters = {}
    for _, e in ipairs(episodeEntries(body)) do
        chapters[#chapters + 1] = { title = e.title, url = bookUrl .. "?ep=" .. e.kod }
    end
    return chapters
end

-- Мобильный шаблон (/templates/smartphone/) другой: карточки — article.post,
-- у страницы книги нет блока с рейтингом и описанием. Плагин разбирает
-- десктопную вёрстку, поэтому просим десктопный UA (без хардкода строки).
function getUserAgentPreset()
    ensureEngine()
    return "Chrome Desktop"
end

-- ── Потоки ──

-- Хостов, которые «висят» или не дают ссылку по HTTP, у этого сайта нет:
-- плеер один (/frame5.php), чужих embed-iframe не используется. Поэтому
-- SKIP_HOSTS пуст — отсеиваются только мёртвые варианты качества живой
-- HEAD-пробой (см. probeStreams).

local PROBE_TIMEOUT = 5000

-- Качество берётся из пути CDN: /720/<id>.mp4 — «720p (HD)», а std.miskuzi.link
--/<id>.mp4 сайт сам подписывает «480p (SD)».
-- UNVERIFIED: ветки кроме 720p/480p не исполнялись — на сайте встречались
-- только эти два качества и только /720/ в пути CDN.
local function qualityOf(url)
    local q = url:match("/(%d%d%d%d?)/[^/]+%.mp4")
    if q then return q .. "p" end
    return "480p"
end

-- Приоритет внутри качества: URL с &ip= (свежие, привязаны к IP запросившего)
-- → обычные → download-зеркала &d=1 (замерено 2026-12-08: LibreSSL/curl
-- валит TLS 1.3 handshake на hd./std.miskuzi.link, TLS 1.2 отвечает 206;
-- клиент приложения получает 206 — поэтому они просто в конце списка).
local function rankOf(url)
    if url:find("&ip=", 1, true) then return 1 end
    if url:find("&d=1", 1, true) then return 3 end
    return 2
end

-- Уникальные mp4-кандидаты страницы плеера: дедуп по host+path (разные
-- query-варианты одного файла схлопываются в лучший по рангу).
local function collectStreams(body)
    local byKey, list = {}, {}
    for found in body:gmatch('https?://[%w%.%-]+/[^"\'%s<>]*%.mp4[^"\'%s<>]*') do
        local url = found:gsub("&amp;", "&")
        local key = url:match("^https?://([^?]+)") or url
        local cand = byKey[key]
        if not cand then
            byKey[key] = { url = url, quality = qualityOf(url), rank = rankOf(url) }
            list[#list + 1] = byKey[key]
        elseif rankOf(url) < cand.rank then
            cand.url = url
            cand.rank = rankOf(url)
        end
    end
    return list
end

-- HEAD-проба живости: один батч на все кандидаты. 4xx/5xx выбрасываются,
-- сетевые ошибки (code -1) остаются последним резервом — так 480p старого
-- тайтла не пропадает из-за TLS-капризов CDN на конкретном клиенте.
local function probeStreams(candidates)
    if #candidates == 0 then return {} end
    local reqs = {}
    for i, c in ipairs(candidates) do
        reqs[i] = { url = c.url, method = "HEAD", timeout = PROBE_TIMEOUT }
    end
    local responses = http_get_batch(reqs, { timeout = PROBE_TIMEOUT })
    local ok, soft, hard = {}, {}, {}
    for i, c in ipairs(candidates) do
        local r = responses[i]
        local code = type(r) == "table" and tonumber(r.code) or -1
        if code and code >= 200 and code < 400 then
            ok[#ok + 1] = c
        elseif code and code >= 400 then
            hard[#hard + 1] = c
            c.code = code
        else
            soft[#soft + 1] = c
        end
    end
    for _, c in ipairs(hard) do
        log_error("AnimeVost: " .. c.quality .. " " .. c.url:match("^https?://([^/?]+)") ..
            " — пропущен: HTTP " .. tostring(c.code))
    end
    local ordered = {}
    for _, group in ipairs({ ok, soft }) do
        for _, c in ipairs(group) do ordered[#ordered + 1] = c end
    end
    return ordered
end

-- Один вариант на качество (зеркала одного файла — не отдельные источники),
-- 720p раньше 480p. Возвращаются только URL, прошедшие пробу.
local function pickStreams(candidates)
    local ranked = {}
    for i, c in ipairs(candidates) do ranked[i] = { c = c, i = i } end
    table.sort(ranked, function(a, b)
        local qa = tonumber(a.c.quality:match("%d+")) or 0
        local qb = tonumber(b.c.quality:match("%d+")) or 0
        if qa ~= qb then return qa > qb end
        return a.i < b.i
    end)
    local streams, seen = {}, {}
    for _, entry in ipairs(ranked) do
        local c = entry.c
        if not seen[c.quality] then
            seen[c.quality] = true
            streams[#streams + 1] = c
        end
    end
    return streams
end

-- Серии без номера (фильмы: «Фильм»/«ОВА») отдают разные kod — каждый
-- разбирается тем же путём.
function getVideoList(episodeUrl)
    ensureEngine()
    local kod = episodeUrl:match("[?&]ep=(%d+)")
    if not kod then
        log_error("AnimeVost: в URL серии нет ep=<kod>: " .. episodeUrl)
        return nil
    end
    local body = FETCH.page(baseUrl .. "/frame5.php?play=" .. kod)
    if not body then
        log_error("AnimeVost: страница плеера недоступна (kod " .. kod .. ")")
        return nil
    end

    local alive = probeStreams(collectStreams(body))
    local sources, seen = {}, {}
    for _, c in ipairs(pickStreams(alive)) do
        SOURCES.push(sources, seen, {
            url = c.url,
            quality = c.quality,
            -- CDN отдаёт mp4 и без Referer (проверено 2026-12-08), но стандарт
            -- требует Referer источника в каждом варианте — это страница серии,
            -- из которой получен код плеера (дефолт движка подставил бы сам CDN).
            headers = { ["Referer"] = episodeUrl },
        })
    end
    if #sources == 0 then
        log_error("AnimeVost: ни один поток не прошёл проверку (kod " .. kod .. ")")
        return nil
    end
    return sources
end
