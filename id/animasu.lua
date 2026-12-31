-- Animasu (v18.animasu.dog) — WordPress, тема animestream.
-- Каталог — /pencarian/?urutan=baru&halaman=N (10 карточек .bsx, пейджер .hpage
-- a.r с halaman=); поиск — /?s=q и /page/N/?s=q (.pagination со ссылками
-- /page/<N>/); фильтры — форма div.quickfilter на /pencarian/ (genre[],
-- karakter[], season[], status, tipe, urutan — build /pencarian/?…&halaman=N).
-- Книга — /anime/<slug>/: h1[itemprop=headline], og:image / .thumb img,
-- .sinopsis [itemprop=articleBody], .spe (Status/Sedang Tayang…), .rating
-- strong (Rating 8.20), .spe a[href*="/genre/"], time[itemprop=dateModified],
-- #daftarepisode li a[href*="/nonton-"] (сайт отдаёт новые→старые).
-- Эпизод — select.mirror (base64 option → iframe, lib mirrors), потоки —
-- через autoresolve (hoster-либы: blogger, youupload, mega,
-- vidhide/morencius, gdriveplayer, desustream, filedon, okru, dailymotion;
-- vidhidepro → morencius rewrite в vidhide; abyssplayer (SW-шифрованные
-- чанки) и др. мёртвые хосты в DEAD). Неразрешённые — mime="embed" в конец
-- списка.
-- Разведка и проверка — 2026-12-31 (live-прогоны ep1/ep12 Ao no Hako S2).
-- UNVERIFIED: mega:// и mime="embed" на устройстве, хостеры okru /
-- dailymotion / gdriveplayer / desustream / filedon (в ep1/ep12 не встретились).

id           = "animasu"
name         = "Animasu"
version      = "1.0.1"
baseUrl      = "https://v18.animasu.dog/"
local SITE   = "https://v18.animasu.dog"
language     = "id"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/animasu.png"

local PAGE_TIMEOUT = 15000

-- ============ Guard: engine-API + общие либы (новые сборки NoveLA) ============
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
local MIRRORS = tryLib("mirrors")
local AUTO    = tryLib("autoresolve")

local function ensureEngine()
    local missing = {}
    -- Движковые API хостер-модулей Animasu: base64_decode (mirrors: option
    -- iframe; blogger), unpack_packed (vidhide), base64_decode_bytes + md5 +
    -- aes_ctr (abyssplayer); url_encode — каталог/поиск/фильтры.
    for _, name in ipairs({
        "url_encode", "base64_decode", "unpack_packed",
        "base64_decode_bytes", "md5", "aes_ctr",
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
    if not URLS or not FETCH or not MIRRORS or not AUTO then
        show_error("Libraries not loaded",
            "Open the extensions screen and tap update, then restart the app. " .. (libErr or ""))
        error("Shared libraries not loaded", 0)
    end
end

local function absUrl(href)
    return URLS.absUrl(baseUrl, href)
end

local function fetchPage(url)
    return FETCH.page(url, { timeout = PAGE_TIMEOUT })
end

-- ============ Каталог, поиск, фильтры ============

local function collectCards(body)
    local items, seen = {}, {}
    if type(body) ~= "string" then return items end
    for _, card in ipairs(html_select(body, ".bsx")) do
        local a = html_select_first(card.html, 'a[href*="/anime/"]')
        if a then
            local href = a:attr("href") or a.href
            local url = absUrl(href)
            local titleEl = html_select_first(card.html, ".tt")
            local title = ""
            if titleEl then title = string_clean(html_text(titleEl.html)) end
            if title == "" then
                local attrTitle = a:attr("title")
                if type(attrTitle) == "string" then title = string_clean(attrTitle) end
            end
            if url ~= "" and title ~= "" and not seen[url] then
                seen[url] = true
                local item = { title = title, url = url }
                local img = html_select_first(card.html, "img")
                if img then
                    local src = img:attr("data-src")
                    if type(src) ~= "string" or src == "" then src = img:attr("src") end
                    if type(src) == "string" and src ~= "" then item.cover = absUrl(src) end
                end
                for _, spec in ipairs({
                    { ".typez", "topRightBadge" },
                    { ".epx", "bottomLeftBadge" },
                    { ".sb", "bottomRightBadge" },
                }) do
                    local badgeEl = html_select_first(card.html, spec[1])
                    if badgeEl then
                        local text = string_clean(html_text(badgeEl.html))
                        if text ~= "" then item[spec[2]] = text end
                    end
                end
                items[#items + 1] = item
            end
        end
    end
    return items
end

-- Пейджер /pencarian/ (каталог и фильтры): .hpage a.r с halaman=<next>.
-- На последней странице .hpage остаётся, но a.r нет (последняя — 484-я).
-- Если .hpage нет вовсе — fallback на 10 карточек.
local function pagerHasNext(body, nextPage)
    local nextEl = html_select_first(body, ".hpage a.r")
    if nextEl then
        local href = nextEl:attr("href") or ""
        if href == "" then return true end
        return href:find("halaman=" .. tostring(nextPage), 1, true) ~= nil
    end
    if html_select_first(body, ".hpage") then return false end
    return #collectCards(body) >= 10
end

-- Поиск: .pagination со ссылкой /page/<next>/ (WordPress).
local function searchHasNext(body, nextPage)
    local needle = "/page/" .. tostring(nextPage) .. "/"
    for _, a in ipairs(html_select(body, ".pagination a")) do
        local href = a:attr("href") or a.href or ""
        if href:find(needle, 1, true) then return true end
    end
    return html_select_first(body, ".pagination a.next") ~= nil
end

function getCatalogList(index)
    ensureEngine()
    index = tonumber(index) or 0
    local page = index + 1
    local body = fetchPage(SITE .. "/pencarian/?urutan=baru&halaman=" .. page)
    if not body then return { items = {}, hasNext = false } end
    return { items = collectCards(body), hasNext = pagerHasNext(body, page + 1) }
end

function getCatalogSearch(index, query)
    ensureEngine()
    index = tonumber(index) or 0
    if type(query) ~= "string" or query == "" then
        return { items = {}, hasNext = false }
    end
    local page = index + 1
    local url
    if page <= 1 then
        url = SITE .. "/?s=" .. url_encode(query)
    else
        url = SITE .. "/page/" .. page .. "/?s=" .. url_encode(query)
    end
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = collectCards(body), hasNext = searchHasNext(body, page + 1) }
end

-- Форма div.quickfilter: input[name="genre[]"], karakter[], season[],
-- status, tipe, urutan + label[for=<id>] с текстом пункта.
local function parseFilterForm(formHtml)
    local labels = {}
    for _, el in ipairs(html_select(formHtml, "label[for]")) do
        local forId = el:attr("for")
        if type(forId) == "string" and forId ~= "" and labels[forId] == nil then
            labels[forId] = string_clean(html_text(el.html))
        end
    end
    local groups = {
        ["genre[]"] = {}, ["karakter[]"] = {}, ["season[]"] = {},
        status = {}, tipe = {}, urutan = {},
    }
    local seen = {}
    for _, el in ipairs(html_select(formHtml, "input")) do
        local name = el:attr("name")
        local group = type(name) == "string" and groups[name] or nil
        if group then
            local value = el:attr("value")
            if value ~= nil then
                local dedup = name .. "\0" .. value
                if not seen[dedup] then
                    seen[dedup] = true
                    local label = labels[el:attr("id") or ""] or ""
                    if label == "" then
                        label = value ~= "" and value or "Semua"
                    end
                    group[#group + 1] = { value = value, label = label }
                end
            end
        end
    end
    return groups
end

local _filterCache = nil

function getFilterList()
    ensureEngine()
    if _filterCache then return _filterCache end
    local body = fetchPage(SITE .. "/pencarian/")
    if not body then return {} end
    local form = html_select_first(body, "div.quickfilter form")
    local formHtml = form and form.html or body
    local groups = parseFilterForm(formHtml)
    local genre = groups["genre[]"]
    local karakter = groups["karakter[]"]
    local season = groups["season[]"]
    local status = groups.status
    local tipe = groups.tipe
    local urutan = groups.urutan
    if #genre == 0 or #karakter == 0 or #season == 0
        or #status == 0 or #tipe == 0 or #urutan == 0 then
        log_error("Animasu: filter form not parsed (genre=" .. #genre .. " karakter=" .. #karakter ..
            " season=" .. #season .. " status=" .. #status .. " tipe=" .. #tipe ..
            " urutan=" .. #urutan .. ")")
        return {}
    end
    -- Select «Season»: 140 значений сайта; пустой «Semua» — чтобы снимать фильтр.
    local seasonOpts = { { value = "", label = "Semua" } }
    for _, o in ipairs(season) do seasonOpts[#seasonOpts + 1] = o end
    _filterCache = {
        { type = "checkbox", key = "genre",    label = "Genre",    options = genre },
        { type = "checkbox", key = "karakter", label = "Karakter", options = karakter },
        { type = "select", key = "season",  label = "Season",  defaultValue = "",     options = seasonOpts },
        { type = "select", key = "status",  label = "Status",  defaultValue = "",     options = status },
        { type = "select", key = "tipe",    label = "Tipe",    defaultValue = "",     options = tipe },
        { type = "select", key = "urutan",  label = "Urutan",  defaultValue = "baru", options = urutan },
    }
    return _filterCache
end

-- Значение фильтра: строка, таблица (как присылает движок) или nil.
local function valueList(v)
    local out = {}
    if type(v) == "table" then
        for _, x in ipairs(v) do
            if type(x) == "string" and x ~= "" then out[#out + 1] = x end
        end
    elseif type(v) == "string" and v ~= "" then
        out[1] = v
    end
    return out
end

local function firstValue(v)
    local list = valueList(v)
    return list[1] or ""
end

function getCatalogFiltered(index, filters)
    ensureEngine()
    index = tonumber(index) or 0
    if type(filters) ~= "table" then filters = {} end
    local params = {}
    for _, v in ipairs(valueList(filters.genre_included)) do
        params[#params + 1] = "genre%5B%5D=" .. url_encode(v)
    end
    for _, v in ipairs(valueList(filters.karakter_included)) do
        params[#params + 1] = "karakter%5B%5D=" .. url_encode(v)
    end
    local season = firstValue(filters.season)
    if season ~= "" then params[#params + 1] = "season%5B%5D=" .. url_encode(season) end
    local status = firstValue(filters.status)
    if status ~= "" then params[#params + 1] = "status=" .. url_encode(status) end
    local tipe = firstValue(filters.tipe)
    if tipe ~= "" then params[#params + 1] = "tipe=" .. url_encode(tipe) end
    local urutan = firstValue(filters.urutan)
    if urutan ~= "" then params[#params + 1] = "urutan=" .. url_encode(urutan) end
    local page = index + 1
    params[#params + 1] = "halaman=" .. page
    local body = fetchPage(SITE .. "/pencarian/?" .. table.concat(params, "&"))
    if not body then return { items = {}, hasNext = false } end
    return { items = collectCards(body), hasNext = pagerHasNext(body, page + 1) }
end

-- ============ Страница книги ============

local function statusFromSpe(body)
    local spe = html_select_first(body, ".spe")
    if not spe then return nil end
    for _, span in ipairs(html_select(spe.html, "span")) do
        local text = string_clean(html_text(span.html))
        local pos = text:find("Status:", 1, true)
        if pos then
            local value = string_clean(text:sub(pos + 7))
            if value ~= "" then return value end
        end
    end
    return nil
end

-- Живые страницы: «Sedang Tayang 🔥» / «Selesai ✓» (старые — «Selesai
-- Tayang») / «Segera Tayang ⏳».
local function mapStatus(raw)
    if raw:find("Sedang Tayang", 1, true) then return "Ongoing" end
    if raw:find("Selesai", 1, true) then return "Completed" end
    if raw:find("Segera Tayang", 1, true) then return "Upcoming" end
    return raw
end

function getBookTitle(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "h1[itemprop='headline']")
    if not el then return nil end
    local title = string_clean(html_text(el.html))
    if title == "" then return nil end
    return title
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local cover = html_attr(body, "meta[property='og:image']", "content")
    if type(cover) ~= "string" or cover == "" then
        local img = html_select_first(body, ".thumb img")
        if img then
            cover = img:attr("data-src")
            if type(cover) ~= "string" or cover == "" then cover = img:attr("src") end
        end
    end
    if type(cover) ~= "string" or cover == "" then
        cover = html_attr(body, ".thumb meta[itemprop='url']", "content")
    end
    if type(cover) ~= "string" or cover == "" then return nil end
    local url = absUrl(cover)
    if url == "" then return nil end
    return url
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".sinopsis [itemprop='articleBody']")
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    if text == "" then return nil end
    return text
end

function getBookStatus(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local raw = statusFromSpe(body)
    if not raw then return nil end
    return mapStatus(raw)
end

function getBookRating(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".rating strong")
    local text = ""
    if el then text = string_clean(html_text(el.html)) end
    local value = text:match("(%d+[%.,]%d+)") or text:match("(%d+)")
    if not value then
        local score = html_select_first(body, "select.score")
        if score then
            local attr = score:attr("data-current-rating")
            if type(attr) == "string" and attr ~= "" then value = attr end
        end
    end
    if not value then return nil end
    value = (value:gsub(",", "."))
    return value .. "/10"
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local spe = html_select_first(body, ".spe")
    if not spe then return {} end
    local out, seen = {}, {}
    for _, a in ipairs(html_select(spe.html, "a[href*='/genre/']")) do
        local g = string_clean(html_text(a.html))
        if g ~= "" and not seen[g] then
            seen[g] = true
            out[#out + 1] = g
        end
    end
    return out
end

function getBookLastUpdate(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local dt = html_attr(body, "time[itemprop='dateModified']", "datetime")
    if type(dt) ~= "string" or dt == "" then
        dt = html_attr(body, ".spe time[datetime]", "datetime")
    end
    if type(dt) ~= "string" or dt == "" then return nil end
    local date = dt:match("(%d%d%d%d%-%d%d%-%d%d)")
    if not date then return nil end
    return date
end

function getChapterList(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local rows, seen = {}, {}
    for _, a in ipairs(html_select(body, "#daftarepisode li a[href*='/nonton-']")) do
        local href = a:attr("href") or a.href
        local url = absUrl(href)
        if url ~= "" and not seen[url] then
            seen[url] = true
            local title = string_clean(html_text(a.html))
            local num = tonumber(url:match("episode%-(%d+)"))
                or tonumber(title:match("Episode%s+(%d+)"))
            if title == "" then
                title = num and ("Episode " .. num) or "Episode"
            end
            rows[#rows + 1] = { title = title, url = url, num = num, idx = #rows + 1 }
        end
    end
    table.sort(rows, function(x, y)
        if x.num and y.num and x.num ~= y.num then return x.num < y.num end
        if x.num and not y.num then return true end
        if y.num and not x.num then return false end
        return x.idx < y.idx
    end)
    local out = {}
    for _, r in ipairs(rows) do out[#out + 1] = { title = r.title, url = r.url } end
    return out
end

-- ============ Потоки эпизода ============

local function streamGroup(stream)
    if type(stream.url) == "string" and stream.url:find("^mega://") then return 2 end
    if stream.mime == "embed" then return 3 end
    if type(stream.url) == "string" and stream.url:find("^https?://") then return 1 end
    return 3
end

local function hostOf(url)
    return ((url or ""):match("^https?://([^/?#]+)") or ""):lower()
end

local RESOLVER_NAMES = {
    blogger = "Blogger",
    mega = "MEGA",
    abyssplayer = "Abyssplayer",
    vidhide = "VidHide",
    yourupload = "YourUpload",
    gdriveplayer = "GDrive",
    okru = "OK.ru",
    dailymotion = "Dailymotion",
    desustream = "DesuStream",
    filedon = "Filedon",
    rpmpub = "RPM",
}

local HOST_NAMES = {
    ["www.yourupload.com"] = "YourUpload",
    ["yourupload.com"] = "YourUpload",
    ["player.abyssplayer.com"] = "Abyssplayer",
    ["abyssplayer.com"] = "Abyssplayer",
    ["vidhidepro.com"] = "VidHide",
    ["www.vidhidepro.com"] = "VidHide",
    ["morencius.com"] = "VidHide",
    ["www.morencius.com"] = "VidHide",
}

local function resolverDisplay(id)
    if type(id) ~= "string" or id == "" then return "" end
    return RESOLVER_NAMES[id:lower()] or id
end

local function hostDisplay(host)
    if type(host) ~= "string" or host == "" then return "" end
    local name = HOST_NAMES[host]
    if name then return name end
    return (host:gsub("^www%.", ""))
end

-- Mirror label is the part before the first " · " (e.g. "480p [1]").
local function baseLabel(quality)
    local q = type(quality) == "string" and quality or ""
    local pos = q:find(" · ", 1, true)
    if pos then q = q:sub(1, pos - 1) end
    return q
end

function getVideoList(episodeUrl)
    ensureEngine()
    local r = http_get(episodeUrl, { timeout = PAGE_TIMEOUT })
    if not r.success then
        log_error("Animasu: episode request failed (HTTP " .. tostring(r.code) .. ") " .. tostring(episodeUrl))
        return {}
    end
    local options = MIRRORS.mirrorOptions(r.body, SITE)
    if type(options) ~= "table" or #options == 0 then
        log_error("Animasu: no mirror options on " .. tostring(episodeUrl))
        return {}
    end
    local entries = {}
    for _, opt in ipairs(options) do
        if type(opt.embed) == "string" and opt.embed ~= "" then
            entries[#entries + 1] = {
                url   = opt.embed,
                label = type(opt.label) == "string" and opt.label or "",
            }
        end
    end
    if #entries == 0 then return {} end

    local resolved, unresolved = AUTO.resolveAll(entries, {
        referer = baseUrl,
        timeout = PAGE_TIMEOUT,
    })

    local all = {}
    if type(resolved) == "table" then
        for _, item in ipairs(resolved) do
            local base = baseLabel(item.quality)
            local resolver = type(item.resolver) == "string" and item.resolver or ""
            local name = resolverDisplay(resolver)
            local quality
            if name == "" then
                quality = base
            elseif base == "" then
                quality = name
            elseif base:lower():find(name:lower(), 1, true) then
                quality = base
            else
                quality = base .. " · " .. name
            end
            if quality == "" then quality = "Stream" end
            all[#all + 1] = {
                url      = item.url,
                quality  = quality,
                mime     = item.mime,
                headers  = item.headers,
                resolver = resolver,
            }
        end
    end
    if type(unresolved) == "table" then
        for _, item in ipairs(unresolved) do
            local base = type(item.label) == "string" and item.label or ""
            local name = hostDisplay(hostOf(item.url))
            local quality
            if name == "" then
                quality = base
            elseif base == "" then
                quality = name
            else
                quality = base .. " · " .. name
            end
            if quality == "" then quality = "embed" end
            all[#all + 1] = {
                url     = item.url,
                quality = quality,
                mime    = "embed",
            }
        end
    end

    -- HTTP (hls/mp4) → mega:// → embed; порядок внутри группы — исходный.
    local decorated = {}
    for i, s in ipairs(all) do
        decorated[#decorated + 1] = {
            s = s,
            group = streamGroup(s),
            idx = i,
        }
    end
    table.sort(decorated, function(a, b)
        if a.group ~= b.group then return a.group < b.group end
        return a.idx < b.idx
    end)

    local out = {}
    for _, d in ipairs(decorated) do
        local s = d.s
        out[#out + 1] = {
            url     = s.url,
            quality = s.quality,
            mime    = s.mime,
            headers = s.headers,
        }
    end
    if #out == 0 then
        log_error("Animasu: no streams resolved for " .. tostring(episodeUrl))
    end
    return out
end
