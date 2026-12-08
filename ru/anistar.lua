-- AniStar — видео-плагин NoveLA (content_type = "video")
-- Сайт: https://anistar.org (DLE, ответы в windows-1251) под Cloudflare.
-- Каталог: /anime/ (10 карточек на страницу), пагинация /anime/page/<N>/.
-- Поиск: POST /index.php?do=search, story в windows-1251 (UTF-8 даёт 0 находок).
-- Тайтл: h1[itemprop=name], img.main-img, div.descripts[itemprop=description],
-- span[itemprop=ratingValue] (шкала 10), жанры — ul.head a[href*=/filter/janrs/].
-- Серии: собственный плеер сайта /test/player2/videoas_p2p_new.php?id=<post>&hash=<hash>
-- (iframe в видео-блоке тайтла); внутри страницы плеера лежит `var playlst=[...]`
-- со всеми сериями и ссылками files (HLS) / files_mp4. Отдельных страниц серий нет,
-- поэтому URL серии — <url тайтла>?ep=<media_id>.
-- Потоки: CDN an-media.org; sf2/sfhd требуют Referer (curl: 403 без него, 206 с ним).

content_type = "video"
id          = "anistar"
name        = "AniStar"
version     = "1.0.0"
baseUrl     = "https://anistar.org"
language    = "ru"
charset     = "windows-1251"
icon        = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/anistar.png"
-- Cloudflare «Just a moment…» на всех страницах: движок решает челлендж сам.
cf_options  = { whitelist = false }

-- ── GUARD: старые сборки без require_lib ────────────────────────────────
-- Top-level обязан загрузиться без новых API (иначе плагин молча исчезает из
-- списка источников), поэтому либы грузятся через pcall, а ошибка поднимается
-- из публичных функций.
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

local function ensureEngine()
    local missing = {}
    if not HAS_LIBS then missing[#missing + 1] = "require_lib" end
    if URLS == nil then missing[#missing + 1] = "urls" end
    if FETCH == nil then missing[#missing + 1] = "fetch" end
    if META == nil then missing[#missing + 1] = "meta" end
    if SOURCES == nil then missing[#missing + 1] = "sources" end
    if #missing > 0 then
        show_error("Please update NoveLA",
            "This plugin needs new functions or libraries (" .. table.concat(missing, ", ") ..
            "). Please update the application to the latest version." ..
            (libErr and (" " .. libErr) or ""))
        error("A newer version of the application is required: " .. table.concat(missing, ","), 0)
    end
end

local PLAYER_DIR = "/test/player2/"
local PAGE_SIZE  = 10
-- Замерено curl: sf2/sfhd отдают 403 без Referer и 206 с ним; sfv работает и
-- без него, но лишний заголовок не мешает.
local STREAM_HEADERS = { ["Referer"] = baseUrl .. "/" }

-- ── Каталог ─────────────────────────────────────────────────────────────
local function catalogUrl(index)
    if index <= 0 then return baseUrl .. "/anime/" end
    return baseUrl .. "/anime/page/" .. (index + 1) .. "/"
end

-- Вёрстку выбирает кука dle_skin: с Android-UA сервер отдаёт мобильный скин
-- (div.plash, без рейтинга и с другой разметкой карточек), полная — div.news.
-- Сессию один раз переводим на полную версию: кука живёт в jar источника, и
-- дальше её получают все запросы (в тестере: /anime/ 22 КБ мобильная → 78 КБ
-- полная, 10 карточек div.news). Один лишний GET на сессию, зато разбор один.
-- UNVERIFIED: мобильный скин не разбирается вовсе — если сайт проигнорирует
-- куку (смена механизма), каталог вернёт 0 карточек, то есть явный FAIL.
local _fullSkin = false
local function ensureFullSkin()
    if _fullSkin then return end
    _fullSkin = true
    local r = http_get(baseUrl .. "/?action_skin_change=1&skin_name=new36")
    if not r.success then
        log_error("AniStar: не удалось переключить полную версию — HTTP " .. tostring(r.code))
    end
end

-- Промо-пост «Новая крутая аниме игра!», закреплённый первым на /anime/ и
-- /new/, — не тайтл, у него нет плеера. Признак сверен с живыми ответами: у
-- него нет строки «Год выпуска» (/filter/year/ есть у всех 40 проверенных
-- карточек и только у него нет).
local function cardItem(html)
    local a = html_select_first(html, ".title_left a")
    if not a or not html:find("/filter/year/", 1, true) then return nil end
    local href = a.href ~= "" and a.href or a:attr("href")
    local title = string_trim(a.text)
    if not href or title == "" then return nil end
    local cover = html_attr(html, "img.main-img", "src")
    local rEl = html_select_first(html, '[itemprop="ratingValue"]')
    local rating = rEl and META.rating(rEl.text) or nil
    return {
        title  = title,
        url    = URLS.absUrl(baseUrl, href),
        cover  = cover and URLS.absUrl(baseUrl, cover) or nil,
        rating = rating and string.format("%s/10", tostring(rating)) or nil,
    }
end

local function parseCards(body)
    local items = {}
    for _, card in ipairs(html_select(body, "div.news")) do
        local item = cardItem(card.html)
        if item then items[#items + 1] = item end
    end
    return items
end

-- Следующая страница есть, пока в пагинаторе осталась ссылка: на последней
-- странице div.button_nav.r содержит <span>»</span> без <a> (замерено живьём:
-- /filter/.../page/<последняя>/ и search стр.2). Счёт карточек ненадёжен —
-- в выдачу поиска вставляются промо-посты без строки /filter/year/, и parseCards
-- их отбрасывает (у «тьма» стр.1: 10 div.news, но 7 настоящих карточек).
local function hasNextPage(body)
    return html_select_first(body, "div.button_nav.r a") ~= nil
end

function getCatalogList(index)
    ensureEngine()
    ensureFullSkin()
    local r = http_get(catalogUrl(index))
    if not r.success then return { items = {}, hasNext = false } end
    local items = parseCards(r.body)
    return { items = items, hasNext = #items > 0 }
end

-- DLE-поиск: story обязан быть в windows-1251 — с UTF-8-байтами сайт отдаёт
-- страницу без результатов (проверено: 0 карточек против 10/20 находок).
-- Пагинация — search_start (1-based) + result_from.
function getCatalogSearch(index, query)
    ensureEngine()
    ensureFullSkin()
    if type(query) ~= "string" or query == "" then
        return { items = {}, hasNext = false }
    end
    local page = index + 1
    local body = "do=search&subaction=search&search_start=" .. page ..
        "&full_search=0&result_from=" .. ((page - 1) * PAGE_SIZE + 1) ..
        "&story=" .. url_encode_charset(query, "windows-1251")
    local r = http_post(baseUrl .. "/index.php?do=search", body, {
        headers = { ["Content-Type"] = "application/x-www-form-urlencoded" },
    })
    if not r.success then return { items = {}, hasNext = false } end
    return { items = parseCards(r.body), hasNext = hasNextPage(r.body) }
end

-- ── Фильтры каталога ────────────────────────────────────────────────────
-- Сайт фильтрует по одному taxonomy-сегменту за запрос: /filter/janrs/<жанр>/
-- и /filter/year/<год>/, пагинация — /filter/.../page/N/ (не ?page=N; замерено
-- живьём). Значение опции — percent-encoded cp1251 (байты из ссылок сайта),
-- label — как в меню «Аниме по жанрам/годам». Каждый жанр сверен живьём:
-- /filter/janrs/<value>/ отдаёт непустую выдачу. Метки «Cедзе» и «Фэнтeзи» в
-- меню с латинскими C/e, а «Боевики» не тег — заменены на реальные «Сёдзе»,
-- «Фэнтези», «Боевик» (тоже проверены). Статуса/типа тайтла в taxonomy нет.
-- Глобальный janrs-фильтр с разделом (category) НЕ комбинируется: замерено,
-- /anime/filter/janrs/<x>/ → 0 карточек, поэтому при выборе раздела жанр и год
-- игнорируются (см. getCatalogFiltered).
local GENRE_OPTIONS = {
    { value = "",                                       label = "Все" },
    { value = "%C1%EE%E5%E2%E8%EA",                     label = "Боевик" },
    { value = "%C2%E0%EC%EF%E8%F0%FB",                  label = "Вампиры" },
    { value = "%C3%E0%F0%E5%EC",                        label = "Гарем" },
    { value = "%C4%E5%F2%E5%EA%F2%E8%E2",               label = "Детектив" },
    { value = "%C4%F0%E0%EC%E0",                        label = "Драма" },
    { value = "%C8%F1%F2%EE%F0%E8%FF",                  label = "История" },
    { value = "%CA%E8%E1%E5%F0%EF%E0%ED%EA",            label = "Киберпанк" },
    { value = "%CA%EE%EC%E5%E4%E8%FF",                  label = "Комедия" },
    { value = "%CC%E0%F5%EE%2D%F1%E5%E4%E7%E5",         label = "Махо-седзе" },
    { value = "%CC%E5%F5%E0",                           label = "Меха" },
    { value = "%CF%E0%F0%EE%E4%E8%E8",                  label = "Пародии" },
    { value = "%D1%B8%ED%E5%ED",                        label = "Сёнен" },
    { value = "%D1%EF%EE%F0%F2",                        label = "Спорт" },
    { value = "%CC%E8%F1%F2%E8%EA%E0",                  label = "Мистика" },
    { value = "%CC%F3%E7%FB%EA%E0%EB%FC%ED%EE%E5",      label = "Музыкальное" },
    { value = "%CF%EE%E2%F1%E5%E4%ED%E5%E2%ED%EE%F1%F2%FC", label = "Повседневность" },
    { value = "%CF%F0%E8%EA%EB%FE%F7%E5%ED%E8%FF",      label = "Приключения" },
    { value = "%D0%EE%EC%E0%ED%F2%E8%EA%E0",            label = "Романтика" },
    { value = "%D1%B8%E4%E7%E5",                        label = "Сёдзе" },
    { value = "%D1%B8%ED%E5%ED%2D%E0%E9",               label = "Сёнен-ай" },
    { value = "%D2%F0%E8%EB%EB%E5%F0",                  label = "Триллер" },
    { value = "%D3%E6%E0%F1%FB",                        label = "Ужасы" },
    { value = "%D4%E0%ED%F2%E0%F1%F2%E8%EA%E0",         label = "Фантастика" },
    { value = "%D4%FD%ED%F2%E5%E7%E8",                  label = "Фэнтези" },
    { value = "%D8%EA%EE%EB%E0",                        label = "Школа" },
    { value = "%DD%F7%F7%E8",                           label = "Эччи" },
}

-- Годы из меню «Аниме по годам»; каждый /filter/year/<год>/ отдаёт непустую
-- выдачу (замерено: 2026→40 стр. … 2000→8 стр.).
local YEAR_OPTIONS = {
    { value = "",     label = "Все" },
    { value = "2026", label = "2026" },
    { value = "2025", label = "2025" },
    { value = "2024", label = "2024" },
    { value = "2023", label = "2023" },
    { value = "2022", label = "2022" },
    { value = "2021", label = "2021" },
    { value = "2020", label = "2020" },
    { value = "2019", label = "2019" },
    { value = "2018", label = "2018" },
    { value = "2017", label = "2017" },
    { value = "2016", label = "2016" },
    { value = "2015", label = "2015" },
    { value = "2014", label = "2014" },
    { value = "2013", label = "2013" },
    { value = "2012", label = "2012" },
    { value = "2011", label = "2011" },
    { value = "2010", label = "2010" },
    { value = "2009", label = "2009" },
    { value = "2008", label = "2008" },
    { value = "2007", label = "2007" },
    { value = "2006", label = "2006" },
    { value = "2005", label = "2005" },
    { value = "2004", label = "2004" },
    { value = "2003", label = "2003" },
    { value = "2002", label = "2002" },
    { value = "2001", label = "2001" },
    { value = "2000", label = "2000" },
}

local FILTER_PATHS = { genre = "/filter/janrs/", year = "/filter/year/" }
local FILTER_ORDER = { "genre", "year" }

-- Разделы каталога (category) — отдельные пути со своими сетками и своей
-- пагинацией /<path>page/N/. Карточки — та же вёрстка div.news (parseCards);
-- замерено: /anime/ 712 стр., /hentai/ 163, /dorams/ 7, по 10 карточек.
local CATEGORY_OPTIONS = {
    { value = "",       label = "Все" },
    { value = "anime",  label = "Аниме" },
    { value = "hentai", label = "Хентай" },
    { value = "dorams", label = "Дорамы" },
}

-- Сортировка — DLE-форма news_set_sort (POST на текущий путь, action=""),
-- cookie dle_sort_cat/dle_direction_cat; GET-параметры порядок не меняют.
-- Значение = "<ключ>:<направление>", пусто — порядок сайта (date/desc).
local SORT_OPTIONS = {
    { value = "",               label = "По умолчанию" },
    { value = "date:desc",      label = "По дате" },
    { value = "rating:desc",    label = "По популярности" },
    { value = "news_read:desc", label = "По посещаемости" },
    { value = "comm_num:desc",  label = "По комментариям" },
    { value = "title:asc",      label = "По алфавиту" },
}

-- Сайт по умолчанию отдаёт date/desc (свежие сверху) — это и есть «По умолчанию».
local DEFAULT_SORT = "date:desc"
local SORT_HEADERS = { ["Content-Type"] = "application/x-www-form-urlencoded" }

-- Тело формы сортировки. set_new_sort/set_direction_sort — имена cookie,
-- которые сервер выставляет (без них POST тело не проставит dle_sort_cat).
local function sortBody(sort)
    local key, dir = sort:match("^([%w_]+):(%a+)$")
    if not key then return nil end
    return "dlenewssortby=" .. key .. "&dledirection=" .. dir ..
        "&set_new_sort=dle_sort_cat&set_direction_sort=dle_direction_cat"
end

function getFilterList()
    ensureEngine()
    return {
        {
            type         = "select",
            key          = "category",
            label        = "Раздел",
            defaultValue = "",
            options      = CATEGORY_OPTIONS,
        },
        {
            type         = "select",
            key          = "genre",
            label        = "Жанр",
            defaultValue = "",
            options      = GENRE_OPTIONS,
        },
        {
            type         = "select",
            key          = "year",
            label        = "Год",
            defaultValue = "",
            options      = YEAR_OPTIONS,
        },
        {
            type         = "select",
            key          = "sort",
            label        = "Сортировка",
            defaultValue = "",
            options      = SORT_OPTIONS,
        },
    }
end

-- Последняя применённая сортировка. Cookie живёт в jar сессии, поэтому POST
-- нужен только при смене значения, а не на каждый вызов.
local _appliedSort = nil

function getCatalogFiltered(index, filters)
    ensureEngine()
    ensureFullSkin()
    local page = index + 1

    -- Путь: раздел перекрывает глобальные фильтры (они с ним не комбинируются),
    -- иначе один taxonomy-сегмент — жанр, затем год, иначе обычный каталог.
    local dir
    local category = filters and filters.category
    if type(category) == "string" and category ~= "" then
        dir = "/" .. category .. "/"
    else
        local path, value
        for _, key in ipairs(FILTER_ORDER) do
            local v = filters and filters[key]
            if type(v) == "string" and v ~= "" then
                path = FILTER_PATHS[key]
                value = v
                break
            end
        end
        if path then dir = path .. value .. "/" else dir = "/anime/" end
    end

    local pageUrl = baseUrl .. dir
    if page > 1 then pageUrl = pageUrl .. "page/" .. page .. "/" end

    -- Сортировка: POST применяет cookie; его же ответ — готовая стр. 1.
    -- Для стр. > 1 POST только ставит cookie, страницу берём GET-ом.
    -- UNVERIFIED: порядок после POST замерен только на /anime/ (все 5 ключей);
    -- на /hentai/, /dorams/ и /filter/.../ форма та же, но не замерялось.
    local sort = filters and filters.sort
    if type(sort) ~= "string" then sort = "" end
    local effective = sort ~= "" and sort or DEFAULT_SORT

    local r
    if effective ~= _appliedSort and (sort ~= "" or _appliedSort ~= nil) then
        local body = sortBody(effective)
        if body then
            local post = http_post(baseUrl .. dir, body, { headers = SORT_HEADERS })
            _appliedSort = effective
            if page <= 1 and post.success then r = post end
        end
    end
    if not r then r = http_get(pageUrl) end
    if not r.success then return { items = {}, hasNext = false } end
    return { items = parseCards(r.body), hasNext = hasNextPage(r.body) }
end

-- ── Метаданные тайтла (один запрос на страницу через fetch.page) ────────
local function bookBody(bookUrl)
    ensureFullSkin()
    return FETCH.page(bookUrl)
end

function getBookTitle(bookUrl)
    ensureEngine()
    local body = bookBody(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, 'h1[itemprop="name"]') or html_select_first(body, "h1")
    if not el then return nil end
    local title = string_trim(el.text)
    if title == "" then return nil end
    return title
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = bookBody(bookUrl)
    if not body then return nil end
    local src = html_attr(body, "img.main-img", "src")
    if not src or src == "" then return nil end
    return URLS.absUrl(baseUrl, src)
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = bookBody(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, 'div.descripts[itemprop="description"]')
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    if text == "" then return nil end
    return text
end

-- Сайт показывает только рейтинг (6.3 из 10); статуса («вышел/онгоинг») в
-- карточке нет — getBookStatus не объявляем.
function getBookRating(bookUrl)
    ensureEngine()
    local body = bookBody(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, '[itemprop="ratingValue"]')
    if not el then return nil end
    local value = META.rating(el.text)
    if not value then return nil end
    return string.format("%s/10", tostring(value))
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = bookBody(bookUrl)
    if not body then return {} end
    local anchors = html_select(body, 'ul.head a[href*="/filter/janrs/"]')
    return META.collectGenres(anchors, { clean = true })
end

-- ── Серии ───────────────────────────────────────────────────────────────
-- Плеер тайтла: в полной вёрстке iframe
-- src="/test/player2/videoas_p2p_new.php?id=<post>&hash=<hash>", в мобильной
-- JS собирает videoas_p2p_new.php?id=<post>&t=<ts>. Плееру достаточно id
-- (замерено: одинаковые 200 и 69155 байт с hash, с t и вовсе без них), поэтому
-- query берётся из разметки как есть. videoas.php — фолбэк, playlst в нём тот же
-- (проверено на живых ответах обоих файлов).
local function playerUrlFor(bookUrl)
    ensureFullSkin()
    local body = FETCH.page(bookUrl)
    if not body then return nil end
    local script, query = body:match('(videoas_p2p_new%.php)%?([^"\']+)')
    -- UNVERIFIED: фолбэк videoas.php не исполнялся — на 7 проверенных тайтлах
    -- всегда был p2p-плеер.
    if not script then
        script, query = body:match('(videoas%.php)%?([^"\']+)')
    end
    if not script or not query:find("id=", 1, true) then return nil end
    return baseUrl .. PLAYER_DIR .. script .. "?" .. query
end

local function mediaPairs(block)
    local out = {}
    if type(block) ~= "string" then return out end
    for quality, url in block:gmatch('title%s*:%s*"([^"]*)"%s*,%s*file%s*:%s*"([^"]+)"') do
        if url ~= "" then out[#out + 1] = { quality = quality, url = url } end
    end
    return out
end

-- Разбор `var playlst=[...]`: у каждой серии title, media_id, files (HLS),
-- files_mp4, files_as. Пару title+media_id однозначно выделяет gmatch (у
-- элементов files title идёт с file, а не с media_id), а блок files режется
-- по позициям media_id соседних серий.
local function parsePlaylist(pageHtml)
    local start = pageHtml:find("playlst=", 1, true)
    if not start then return {} end
    local stop = pageHtml:find("\n];", start, true)
    local blob = pageHtml:sub(start, stop or #pageHtml)

    local entries = {}
    for title, id in blob:gmatch('title%s*:%s*"([^"]*)"%s*,%s*media_id%s*:%s*"(%d+)"') do
        entries[#entries + 1] = { title = string_trim(title), id = id }
    end
    for i, ep in ipairs(entries) do
        local pos = blob:find('media_id:"' .. ep.id .. '"', 1, true)
        local stopPos = #blob + 1
        if entries[i + 1] then
            stopPos = blob:find('media_id:"' .. entries[i + 1].id .. '"', 1, true) or stopPos
        end
        if pos then
            local block = blob:sub(pos, stopPos - 1)
            ep.files = mediaPairs(block:match("files:%[(.-)%]"))
            ep.mp4 = mediaPairs(block:match("files_mp4:%[(.-)%]"))
        end
    end
    return entries
end

local _episodesCache = {}

-- Страница плеера отдаётся в UTF-8 (в отличие от остальных страниц сайта),
-- поэтому charset переопределён для этого запроса.
local function episodes(bookUrl)
    if _episodesCache[bookUrl] then return _episodesCache[bookUrl] end
    local playerUrl = playerUrlFor(bookUrl)
    if not playerUrl then
        log_error("AniStar: на странице тайтла нет плеера — " .. bookUrl)
        return {}
    end
    local html = FETCH.page(playerUrl, { charset = "UTF-8" })
    if not html then
        log_error("AniStar: страница плеера недоступна — " .. playerUrl)
        return {}
    end
    local eps = parsePlaylist(html)
    if #eps == 0 then
        log_error("AniStar: playlst пуст — " .. playerUrl)
        return {}
    end
    _episodesCache[bookUrl] = eps
    return eps
end

function getChapterList(bookUrl)
    ensureEngine()
    local chapters = {}
    for _, ep in ipairs(episodes(bookUrl)) do
        chapters[#chapters + 1] = {
            title = ep.title,
            url   = bookUrl .. "?ep=" .. ep.id,
        }
    end
    return chapters
end

-- Стандарт видео-плагинов (SKIP_HOSTS + один http_get_batch) здесь не нужен:
-- на странице серии нет сторонних embed-хостов, все потоки отдаёт один
-- собственный плеер сайта одним GET (страница кэшируется fetch.page).
function getVideoList(episodeUrl)
    ensureEngine()
    local bookUrl, id = episodeUrl:match("^(.-)%?ep=(%d+)")
    if not bookUrl then
        log_error("AniStar: URL серии без ?ep= — " .. episodeUrl)
        return nil
    end

    local ep
    for _, item in ipairs(episodes(bookUrl)) do
        if item.id == id then ep = item break end
    end
    if not ep then
        log_error("AniStar: media_id " .. id .. " не найден в playlst — " .. bookUrl)
        return nil
    end

    -- `files` — HLS-варианты: 360 идёт прямым .m3u8, 720 — подписанный шлюз sfv
    -- без расширения (curl: Content-Type application/vnd.apple.mpegurl), поэтому
    -- mime задаётся явно, а не по суффиксу URL (он заканчивается на 720.mp4).
    -- files_mp4 — прогрессивный фолбэк, если HLS-ветки нет.
    local sources = {}
    local seen = {}
    local list, mime = ep.files, "hls"
    -- UNVERIFIED: ветка files_mp4 не исполнялась — files непуст на всех 7 тайтлах.
    if #list == 0 then list, mime = ep.mp4, nil end
    -- Качество по убыванию (720p первым; сайт отдаёт 360, 720).
    table.sort(list, function(a, b)
        return (tonumber(a.quality) or 0) > (tonumber(b.quality) or 0)
    end)
    for _, f in ipairs(list) do
        SOURCES.push(sources, seen, {
            url     = f.url,
            quality = tonumber(f.quality) and (f.quality .. "p") or f.quality,
            mime    = mime,
            headers = STREAM_HEADERS,
        })
    end
    if #sources == 0 then return nil end
    return sources
end
