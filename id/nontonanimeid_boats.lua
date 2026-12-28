-- NontonAnimeID.boats (s13.nontonanimeid.boats) — видео-плагин для NoveLA
-- (content_type = "video"). WordPress, тема Kotakanime, за Cloudflare (движок
-- проходит CF сам; cf_options не задаём).
-- Каталог — /anime/ и /anime/page/N/, поиск — /?s=q и /page/N/?s=q,
-- расширенные фильтры — те же /anime/ + query-параметры (sort/status/type/
-- year_min/year_max/score_min/score_max + tristate rating/genre/studio/season:
-- name[]=v / name_ex[]=v). Опции tristate и radio-селектов парсятся из /anime/.
-- Книга — /anime/<slug>/, JSON-LD TVSeries + DOM. Эпизоды — a.episode-item;
-- длинные серии догружаются POST admin-ajax.php action=loadmore2 из
-- misha_loadmore_params2 (base64 data-URI скрипт).
-- Смотрим эпизод: li.kotak_player_option (data-post/type/nume) + nonce из
-- kotakajax → POST player_ajax → iframe s1/s2.kotakanimeid.link/video-embed.
-- Embed-страницы требуют Referer сайта (иначе Turnstile-заглушка); в них
-- XOR+base64 скрипт → __activeSources / cfg.sources с полем file.
-- Streamku (d/k-embed → rpmvip) резолвится через либу rpmvip; ok.ru — okru.
--
-- Разведка и проверка — 2026-12-28 (фикстуры в отчёте задачи).

id           = "nontonanimeid_boats"
name         = "NontonAnimeID.boats"
version      = "1.0.0"
baseUrl      = "https://s13.nontonanimeid.boats/"
local SITE   = "https://s13.nontonanimeid.boats"
language     = "id"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/nontonanimeid_boats.png"

local BATCH_TIMEOUT = 12000
local EMBED_REFERER = SITE .. "/"
local OKRU_REFERER = "https://ok.ru/"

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
local OKRU = tryLib("okru")
local RPMVIP = tryLib("rpmvip")

local function ensureEngine()
    local missing = {}
    -- base64_decode — data-URI скрипты (misha_loadmore/kotakajax, текст);
    -- base64_decode_bytes — бинарный blob XOR-скрипта embed (UTF-8-декод портит байты).
    if rawget(_G, "base64_decode") == nil then missing[#missing + 1] = "base64_decode" end
    if rawget(_G, "base64_decode_bytes") == nil then missing[#missing + 1] = "base64_decode_bytes" end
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
    if not URLS or not OKRU or not RPMVIP then
        show_error("Libraries not loaded",
            "Open the extensions screen and tap update, then restart the app. " .. (libErr or ""))
        error("Shared libraries not loaded", 0)
    end
end

local function absUrl(href)
    return URLS.absUrl(baseUrl, href)
end

-- ============ Страница книги (один http_get на вызов движка) ============

local _pageCache = {}

local function fetchPage(url)
    local cached = _pageCache[url]
    if cached ~= nil then return cached end
    local r = http_get(url, { timeout = 15000 })
    if not r.success then
        log_error("NontonAnimeID: page request failed (HTTP " .. tostring(r.code) .. ") " .. url)
        return nil
    end
    _pageCache[url] = r.body
    return r.body
end

-- ============ JSON / скрипты ============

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

-- JSON-объект из `<script src="data:text/javascript;base64,...">` (или обычного
-- текста скрипта) по маркеру `var name=`/`var name =`.
local function findScriptJson(body, marker, openChar)
    if type(body) ~= "string" then return nil end
    local direct = parseJsonAfterMarker(body, marker, openChar)
    if direct then return direct end
    for b64 in body:gmatch("data:text/javascript;base64,([A-Za-z0-9+/=]+)") do
        local decoded = base64_decode(b64)
        if type(decoded) == "string" and decoded ~= "" then
            local obj = parseJsonAfterMarker(decoded, marker, openChar)
            if obj then return obj end
        end
    end
    return nil
end

local function datePrefix(str)
    if type(str) ~= "string" then return nil end
    return str:match("(%d%d%d%d%-%d%d%-%d%d)")
end

-- ============ Каталог и поиск ============

local function animePageUrl(page)
    if page <= 1 then return SITE .. "/anime/" end
    return SITE .. "/anime/page/" .. page .. "/"
end

local function searchPageUrl(page, query)
    local q = url_encode(query)
    if page <= 1 then return SITE .. "/?s=" .. q end
    return SITE .. "/page/" .. page .. "/?s=" .. q
end

-- Карточка: a.as-anime-card, img[src], .as-anime-title, .as-rating (⭐ 7.24).
local function collectAnimeCards(body)
    local items = {}
    if type(body) ~= "string" then return items end
    for _, card in ipairs(html_select(body, "a.as-anime-card")) do
        local href = card.href
        if type(href) ~= "string" or href == "" then href = card:attr("href") end
        local titleEl = html_select_first(card.html, ".as-anime-title")
        local title = titleEl and string_clean(html_text(titleEl.html)) or ""
        if type(href) == "string" and href ~= "" and title ~= "" then
            local book = { title = title, url = absUrl(href) }
            local img = html_select_first(card.html, "img")
            if img and type(img.src) == "string" and img.src ~= "" then
                book.cover = absUrl(img.src)
            end
            local ratingEl = html_select_first(card.html, ".as-rating")
            if ratingEl then
                local text = html_text(ratingEl.html)
                local value = text:match("(%d+[%.,]%d+)") or text:match("(%d+)")
                if value then
                    value = value:gsub(",", ".")
                    book.rating = value .. "/10"
                end
            end
            items[#items + 1] = book
        end
    end
    return items
end

local function hasNextPage(body)
    return html_select_first(body, "a.ka-pg-btn.is-next") ~= nil
end

function getCatalogList(index)
    ensureEngine()
    index = tonumber(index) or 0
    local body = fetchPage(animePageUrl(index + 1))
    if not body then return { items = {}, hasNext = false } end
    return { items = collectAnimeCards(body), hasNext = hasNextPage(body) }
end

function getCatalogSearch(index, query)
    ensureEngine()
    index = tonumber(index) or 0
    if type(query) ~= "string" or query == "" then
        return { items = {}, hasNext = false }
    end
    local body = fetchPage(searchPageUrl(index + 1, query))
    if not body then return { items = {}, hasNext = false } end
    return { items = collectAnimeCards(body), hasNext = hasNextPage(body) }
end

-- ============ Фильтры ============

-- radio-группа (input[name=key] value=... data-label=...).
local function parseRadioOptions(body, key)
    local out, seen = {}, {}
    for _, el in ipairs(html_select(body, 'input[name="' .. key .. '"]')) do
        local value = el:attr("value")
        if value ~= nil and not seen[value] then
            seen[value] = true
            local label = el:attr("data-label")
            if type(label) ~= "string" or label == "" then label = value ~= "" and value or "All" end
            out[#out + 1] = { value = value, label = label }
        end
    end
    return out
end

local function parseTristateOptions(body)
    local groups = { rating = {}, genre = {}, studio = {}, season = {} }
    local seen = {}
    for _, el in ipairs(html_select(body, "button.tristate-option")) do
        local name = el:attr("data-name")
        local value = el:attr("data-value")
        if name and groups[name] and value and value ~= "" then
            local key = name .. "\0" .. value
            if not seen[key] then
                seen[key] = true
                local label = el:attr("data-label")
                if type(label) ~= "string" or label == "" then label = value end
                groups[name][#groups[name] + 1] = { value = value, label = label }
            end
        end
    end
    return groups
end

function getFilterList()
    ensureEngine()
    local body = fetchPage(SITE .. "/anime/") or ""
    local sortOpts   = parseRadioOptions(body, "sort")
    local statusOpts = parseRadioOptions(body, "status")
    local typeOpts   = parseRadioOptions(body, "type")
    local tri = parseTristateOptions(body)
    if #sortOpts == 0 then
        sortOpts = {
            { value = "series_skor",         label = "Skor" },
            { value = "series_popularity",   label = "Popular" },
            { value = "series_tahun_newest", label = "Terbaru" },
            { value = "series_tahun_oldest", label = "Terlama" },
            { value = "series_title",        label = "Judul" },
        }
    end
    if #statusOpts == 0 then
        statusOpts = {
            { value = "",                 label = "All" },
            { value = "Currently Airing", label = "Currently Airing" },
            { value = "Finished Airing",  label = "Finished Airing" },
        }
    end
    if #typeOpts == 0 then
        typeOpts = {
            { value = "",           label = "All" },
            { value = "CM",         label = "CM" },
            { value = "Movie",      label = "Movie" },
            { value = "Music",      label = "Music" },
            { value = "ONA",        label = "ONA" },
            { value = "OVA",        label = "OVA" },
            { value = "PV",         label = "PV" },
            { value = "Special",    label = "Special" },
            { value = "TV",         label = "TV" },
            { value = "TV Special", label = "TV Special" },
        }
    end
    return {
        { type = "select", key = "sort",   label = "Sort",   defaultValue = "series_skor", options = sortOpts },
        { type = "select", key = "status", label = "Status", defaultValue = "",            options = statusOpts },
        { type = "select", key = "type",   label = "Type",   defaultValue = "",            options = typeOpts },
        { type = "tristate", key = "rating", label = "Rating", options = tri.rating },
        { type = "tristate", key = "genre",  label = "Genre",  options = tri.genre },
        { type = "tristate", key = "studio", label = "Studio", options = tri.studio },
        { type = "tristate", key = "season", label = "Season", options = tri.season },
        { type = "text", key = "year_min",  label = "Year Min",  defaultValue = "" },
        { type = "text", key = "year_max",  label = "Year Max",  defaultValue = "" },
        { type = "text", key = "score_min", label = "Score Min", defaultValue = "" },
        { type = "text", key = "score_max", label = "Score Max", defaultValue = "" },
    }
end

local function addTristateParams(params, filters, key)
    local inc = filters[key .. "_included"]
    if type(inc) == "table" then
        for _, v in ipairs(inc) do
            if type(v) == "string" and v ~= "" then
                params[#params + 1] = key .. "%5B%5D=" .. url_encode(v)
            end
        end
    end
    local exc = filters[key .. "_excluded"]
    if type(exc) == "table" then
        for _, v in ipairs(exc) do
            if type(v) == "string" and v ~= "" then
                params[#params + 1] = key .. "_ex%5B%5D=" .. url_encode(v)
            end
        end
    end
end

function getCatalogFiltered(index, filters)
    ensureEngine()
    index = tonumber(index) or 0
    filters = filters or {}
    local params = {}
    -- Пустое значение status/type означает All — в URL это не передаём.
    local sort = filters.sort
    if type(sort) == "string" and sort ~= "" then
        params[#params + 1] = "sort=" .. url_encode(sort)
    end
    local status = filters.status
    if type(status) == "string" and status ~= "" then
        params[#params + 1] = "status=" .. url_encode(status)
    end
    local type_ = filters.type
    if type(type_) == "string" and type_ ~= "" then
        params[#params + 1] = "type=" .. url_encode(type_)
    end
    addTristateParams(params, filters, "rating")
    addTristateParams(params, filters, "genre")
    addTristateParams(params, filters, "studio")
    addTristateParams(params, filters, "season")
    for _, key in ipairs({ "year_min", "year_max", "score_min", "score_max" }) do
        local v = filters[key]
        if type(v) == "string" and v ~= "" then
            params[#params + 1] = key .. "=" .. url_encode(v)
        end
    end
    local url = animePageUrl(index + 1)
    if #params > 0 then url = url .. "?" .. table.concat(params, "&") end
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = collectAnimeCards(body), hasNext = hasNextPage(body) }
end

-- ============ Страница книги ============

local _ldCache = {}

local function jsonLdSeries(bookUrl, body)
    local cached = _ldCache[bookUrl]
    if cached ~= nil then
        if cached == false then return nil end
        return cached
    end
    local el = html_select_first(body, "script.rank-math-schema-pro")
    local entry = nil
    if el then
        local ok, data = pcall(json_parse, el.html or "")
        if (not ok or type(data) ~= "table") then
            local ok2, data2 = pcall(json_parse, string_trim(html_text(el.html or "")))
            if ok2 and type(data2) == "table" then data = data2 else data = nil end
        end
        if type(data) == "table" then
            local graph = data["@graph"]
            if type(graph) == "table" then
                for _, item in ipairs(graph) do
                    if type(item) == "table" and item["@type"] == "TVSeries" then
                        entry = item
                        break
                    end
                end
            elseif data["@type"] == "TVSeries" then
                entry = data
            end
        end
    end
    _ldCache[bookUrl] = entry or false
    return entry
end

function getBookTitle(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local ld = jsonLdSeries(bookUrl, body)
    if ld and type(ld.name) == "string" then
        local name = string_clean(ld.name)
        if name ~= "" then return name end
    end
    local span = html_select_first(body, "h1.entry-title span[data-title-default]")
    if span then
        local t = span:attr("data-title-default")
        if type(t) ~= "string" or t == "" then t = html_text(span.html) end
        t = t and string_clean(t) or ""
        if t ~= "" then return t end
    end
    local h1 = html_select_first(body, "h1.entry-title")
    if h1 then
        local t = string_clean(html_text(h1.html))
        if t ~= "" then return t end
    end
    return nil
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local img = html_select_first(body, ".anime-card__sidebar img")
    if img and type(img.src) == "string" and img.src ~= "" then
        return absUrl(img.src)
    end
    local ld = jsonLdSeries(bookUrl, body)
    if ld and type(ld.image) == "table" and type(ld.image.url) == "string" then
        local cover = absUrl(ld.image.url)
        if cover ~= "" then return cover end
    end
    return nil
end

function getBookDescription(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".synopsis-prose")
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    return text ~= "" and text or nil
end

function getBookRating(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".anime-card__score .value")
    if not el then return nil end
    local value = string_clean(html_text(el.html))
    if value == "" or not tonumber((value:gsub(",", "."))) then return nil end
    return value .. "/10"
end

function getBookStatus(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".anime-card__quick-info .info-item")
    if not el then return nil end
    local text = string_clean(html_text(el.html))
    return text ~= "" and text or nil
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local genres, seen = {}, {}
    for _, a in ipairs(html_select(body, ".anime-card__genres a.genre-tag")) do
        local g = string_clean(html_text(a.html))
        if g ~= "" and not seen[g] then
            seen[g] = true
            genres[#genres + 1] = g
        end
    end
    if #genres > 0 then return genres end
    local ld = jsonLdSeries(bookUrl, body)
    if ld and type(ld.genre) == "table" then
        for _, g in ipairs(ld.genre) do
            if type(g) == "string" then
                local name = string_clean(g)
                if name ~= "" and not seen[name] then
                    seen[name] = true
                    genres[#genres + 1] = name
                end
            end
        end
    end
    return genres
end

local function maxEpisodeDate(body, ld)
    local latest = nil
    local function take(str)
        local d = datePrefix(str)
        if d and (not latest or d > latest) then latest = d end
    end
    if type(body) == "string" then
        for _, t in ipairs(html_select(body, "time.ep-date")) do
            take(t:attr("datetime"))
        end
        for _, t in ipairs(html_select(body, "time")) do
            take(t:attr("datetime"))
        end
    end
    if ld and type(ld.episode) == "table" then
        for _, ep in ipairs(ld.episode) do
            if type(ep) == "table" then take(ep.datePublished) end
        end
    end
    return latest
end

function getBookLastUpdate(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local ld = jsonLdSeries(bookUrl, body)
    return maxEpisodeDate(body, ld)
end

local function parseEpisodeAnchors(html, rows)
    local before = #rows
    if type(html) ~= "string" or html == "" then return 0 end
    for _, a in ipairs(html_select(html, "a.episode-item")) do
        local href = a.href
        if type(href) ~= "string" or href == "" then href = a:attr("href") end
        local titleEl = html_select_first(a.html, ".ep-title")
        local title = titleEl and string_clean(html_text(titleEl.html)) or ""
        local url = type(href) == "string" and href ~= "" and absUrl(href) or ""
        if url ~= "" then
            if title == "" then
                local num = url:match("%-episode%-(%d+)")
                title = num and ("Episode " .. num) or "Episode"
            end
            local timeEl = html_select_first(a.html, "time.ep-date")
            if not timeEl then timeEl = html_select_first(a.html, "time") end
            local dt = nil
            if timeEl then
                dt = timeEl:attr("datetime")
                if type(dt) ~= "string" or dt == "" then dt = timeEl.text end
            end
            rows[#rows + 1] = {
                title    = title,
                url      = url,
                uploaded = datePrefix(dt),
            }
        end
    end
    return #rows - before
end

function getChapterList(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local rows = {}
    parseEpisodeAnchors(body, rows)

    -- Длинные серии: misha_loadmore_params2 в base64 data-URI скрипте.
    local params = findScriptJson(body, "var misha_loadmore_params2", "{")
    if params and params.nonce and params.posts ~= nil then
        local ajaxUrl = params.ajaxurl or "/wp-admin/admin-ajax.php"
        if type(ajaxUrl) == "string" and ajaxUrl:sub(1, 1) == "/" then
            ajaxUrl = SITE .. ajaxUrl
        elseif type(ajaxUrl) == "string" and not ajaxUrl:find("^https?://") then
            ajaxUrl = SITE .. "/" .. ajaxUrl
        end
        local posts = params.posts
        if type(posts) == "table" then posts = json_stringify(posts) end
        local cur = tonumber(params.current_page) or 1
        local maxp = tonumber(params.max_page) or 0
        local guard = 0
        while type(ajaxUrl) == "string" and posts and maxp > 0 and cur <= maxp and guard < 200 do
            guard = guard + 1
            local fields = "action=loadmore2"
                .. "&nonce=" .. url_encode(tostring(params.nonce))
                .. "&query=" .. url_encode(tostring(posts))
                .. "&page=" .. cur
                .. "&type=" .. url_encode(tostring(params.type or ""))
                .. "&posts_to_display=" .. url_encode(tostring(params.posts_to_display or ""))
                .. "&is_large_series=" .. url_encode(tostring(params.is_large_series or ""))
                .. "&total_posts=" .. url_encode(tostring(params.total_posts or ""))
            local r = http_post(ajaxUrl, fields, {
                headers = { ["Referer"] = bookUrl },
            })
            if not r.success then
                log_error("NontonAnimeID: loadmore failed (HTTP " .. tostring(r.code) .. ") page " .. cur)
                break
            end
            local frag = type(r.body) == "string" and r.body or ""
            local trimmed = string_trim(frag)
            if trimmed == "" or trimmed == "0" then break end
            local added = parseEpisodeAnchors(frag, rows)
            if added == 0 then break end
            cur = cur + 1
        end
    end

    -- Дублы (между DOM и догрузкой) убираем, страницу сайт отдаёт новые→старые.
    local seen, dedup = {}, {}
    for _, row in ipairs(rows) do
        if not seen[row.url] then
            seen[row.url] = true
            dedup[#dedup + 1] = row
        end
    end
    local chapters = {}
    for i = #dedup, 1, -1 do chapters[#chapters + 1] = dedup[i] end
    return chapters
end

-- ============ Embed-декодер (XOR + base64) ============

-- XOR двух байтов без битовых операторов (сандбокс Lua 5.1/LuaJ).
local function bxor8(a, b)
    local r, p = 0, 1
    for _ = 1, 8 do
        local ab, bb = a % 2, b % 2
        if ab ~= bb then r = r + p end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        p = p * 2
    end
    return r
end

local function xorBytes(raw, key)
    local out = {}
    local klen = #key
    for i = 1, #raw do
        out[i] = string.char(bxor8(string.byte(raw, i), key[((i - 1) % klen) + 1]))
    end
    return table.concat(out)
end

-- Obfuscated embed: var s='...'.split(',') → ключ (num - N*(j+3))&255,
-- base64 в _w['at'+'ob']('...'['...']) → XOR → JS с __activeSources/cfg.
local function decodeObfuscated(body)
    if type(body) ~= "string" then return nil end
    local sLit = body:match("var s='([%d,]+)'") or body:match('var s="([%d,]+)"')
    if not sLit then return nil end
    local multStr = body:match("parseInt%s*%(%s*s%[j%]%s*,%s*10%s*%)%s*%-%s*(%d+)%s*%*%s*%(%s*j%s*%+%s*3%s*%)")
    local mult = tonumber(multStr)
    if not mult then return nil end
    local key = {}
    local idx = 0
    for num in sLit:gmatch("(%d+)") do
        idx = idx + 1
        -- j в JS нулевой: множитель j+3 = (idx-1)+3 = idx+2
        key[idx] = (tonumber(num) - mult * (idx + 2)) % 256
    end
    if #key == 0 then return nil end

    local atpos = string.find(body, "at'+'ob", 1, true)
    if not atpos then return nil end
    local p = string.find(body, "(", atpos, true)
    if not p then return nil end
    local depth, i, quote, escaped, closePos = 0, p, nil, false, nil
    while i <= #body do
        local c = body:sub(i, i)
        if quote then
            if escaped then escaped = false
            elseif c == "\\" then escaped = true
            elseif c == quote then quote = nil end
        else
            if c == "'" or c == '"' then quote = c
            elseif c == "(" then depth = depth + 1
            elseif c == ")" then
                depth = depth - 1
                if depth == 0 then closePos = i break end
            end
        end
        i = i + 1
    end
    if not closePos then return nil end
    local arg = body:sub(p + 1, closePos - 1)
    local parts, j, alen = {}, 1, #arg
    while j <= alen do
        local c = arg:sub(j, j)
        if c == "'" or c == '"' then
            local q = c
            j = j + 1
            local buf = {}
            while j <= alen do
                local cc = arg:sub(j, j)
                if cc == "\\" and j + 1 <= alen then
                    buf[#buf + 1] = arg:sub(j + 1, j + 1)
                    j = j + 2
                elseif cc == q then
                    j = j + 1
                    break
                else
                    buf[#buf + 1] = cc
                    j = j + 1
                end
            end
            parts[#parts + 1] = table.concat(buf)
        else
            j = j + 1
        end
    end
    local b64 = table.concat(parts)
    if b64 == "" then return nil end
    local raw = base64_decode_bytes(b64)
    if type(raw) ~= "string" or raw == "" then return nil end
    return xorBytes(raw, key)
end

local function collectEmbedSources(decoded)
    local out = {}
    local function addList(arr)
        if type(arr) ~= "table" then return end
        for _, item in ipairs(arr) do
            if type(item) == "table" and type(item.file) == "string" and item.file ~= "" then
                out[#out + 1] = { file = item.file, type = item.type, label = item.label }
            end
        end
    end
    local arr = parseJsonAfterMarker(decoded, "__activeSources", "[")
    if arr then addList(arr) end
    if #out == 0 then
        local cfg = parseJsonAfterMarker(decoded, "var cfg", "{")
        if cfg then addList(cfg.sources) end
    end
    return out
end

local function decodeEmbed(body)
    if type(body) ~= "string" or body == "" then return {} end
    local decoded = decodeObfuscated(body)
    if decoded then
        local list = collectEmbedSources(decoded)
        if #list > 0 then return list end
    end
    -- Streamku-вариант: var d="..."; var k="..."; (base64+XOR) → embed URL
    -- (обычно rpmvip; резолвится в getVideoList через либу rpmvip).
    local d = body:match('var d%s*=%s*"([^"]+)"')
    local k = body:match('var k%s*=%s*"([^"]+)"')
    if d and k then
        local raw = base64_decode_bytes(d)
        local rawk = base64_decode_bytes(k)
        if type(raw) == "string" and type(rawk) == "string" and raw ~= "" and rawk ~= "" then
            local url = string_trim(xorBytes(raw, { string.byte(rawk, 1, #rawk) }))
            if url:find("^https?://") then
                return { { file = url } }
            end
        end
    end
    log_error("NontonAnimeID: unknown embed format")
    return {}
end

-- ============ Потоки эпизода ============

local function isOkRu(url)
    local host = URLS.hostOf(url)
    return host == "ok.ru" or host:sub(-6) == ".ok.ru"
end

local function streamMime(file, typeField)
    if type(file) ~= "string" then return nil end
    local low = file:lower()
    if low:find("%.m3u8") then return "hls" end
    if type(typeField) == "string" then
        local tl = typeField:lower()
        if tl:find("mpegurl", 1, true) then return "hls" end
        if tl:find("mp4", 1, true) then return "mp4" end
    end
    if low:find("/go/dl/", 1, true) then return "mp4" end
    return nil
end

function getVideoList(episodeUrl)
    ensureEngine()
    local r = http_get(episodeUrl, { timeout = 15000 })
    if not r.success then
        log_error("NontonAnimeID: episode request failed (HTTP " .. tostring(r.code) .. ") " .. tostring(episodeUrl))
        return {}
    end
    local body = r.body or ""

    local servers, seenServer = {}, {}
    for _, el in ipairs(html_select(body, "li.kotak_player_option")) do
        local post = el:attr("data-post")
        local dtype = el:attr("data-type")
        local nume = el:attr("data-nume")
        if type(post) == "string" and post ~= "" and type(dtype) == "string" and dtype ~= ""
            and type(nume) == "string" and nume ~= "" then
            local label = string_clean(html_text(el.html))
            if label == "" then label = dtype end
            local key = post .. "|" .. dtype .. "|" .. nume
            if not seenServer[key] then
                seenServer[key] = true
                servers[#servers + 1] = {
                    post  = post,
                    dtype = dtype,
                    nume  = nume,
                    label = label,
                }
            end
        end
    end
    if #servers == 0 then
        log_error("NontonAnimeID: no player servers on " .. tostring(episodeUrl))
        return {}
    end

    local kotak = findScriptJson(body, "var kotakajax", "{")
    local nonce = kotak and kotak.nonce or nil
    if type(nonce) ~= "string" or nonce == "" then
        log_error("NontonAnimeID: kotakajax nonce not found on " .. tostring(episodeUrl))
        return {}
    end
    local ajaxUrl = kotak.url or "/wp-admin/admin-ajax.php"
    if type(ajaxUrl) == "string" and ajaxUrl:sub(1, 1) == "/" then
        ajaxUrl = SITE .. ajaxUrl
    elseif type(ajaxUrl) == "string" and not ajaxUrl:find("^https?://") then
        ajaxUrl = SITE .. "/" .. ajaxUrl
    end

    local jobs, seenEmbed = {}, {}
    for _, srv in ipairs(servers) do
        local fields = "action=player_ajax"
            .. "&post=" .. url_encode(srv.post)
            .. "&nume=" .. url_encode(srv.nume)
            .. "&serverName=" .. url_encode(srv.dtype)
            .. "&nonce=" .. url_encode(nonce)
        local pr = http_post(ajaxUrl, fields, {
            headers = {
                ["X-Requested-With"] = "XMLHttpRequest",
                ["Referer"] = episodeUrl,
            },
        })
        if pr.success then
            local iframe = html_select_first(pr.body, "iframe")
            local src = nil
            if iframe then
                src = iframe.src
                if type(src) ~= "string" or src == "" then src = iframe:attr("src") end
            end
            if type(src) == "string" and src ~= "" then
                local embedUrl = absUrl(src)
                if not seenEmbed[embedUrl] then
                    seenEmbed[embedUrl] = true
                    jobs[#jobs + 1] = { embed = embedUrl, label = srv.label }
                end
            else
                log_error("NontonAnimeID: no iframe for server " .. srv.dtype)
            end
        else
            log_error("NontonAnimeID: player_ajax failed (HTTP " .. tostring(pr.code) .. ") for " .. srv.dtype)
        end
    end
    if #jobs == 0 then return {} end

    -- Referer сайта обязателен: без него embed отдаёт Turnstile-заглушку.
    local requests = {}
    for i, job in ipairs(jobs) do
        requests[i] = { url = job.embed, timeout = BATCH_TIMEOUT, headers = { ["Referer"] = EMBED_REFERER } }
    end
    local responses = http_get_batch(requests, { timeout = BATCH_TIMEOUT, headers = { ["Referer"] = EMBED_REFERER } })
    if type(responses) ~= "table" then return {} end

    local sources, seenSource = {}, {}
    local okruJobs, seenOkru = {}, {}
    local rpmJobs, seenRpm = {}, {}
    for i, job in ipairs(jobs) do
        local res = responses[i]
        if type(res) == "table" and res.success and type(res.body) == "string" then
            local list = decodeEmbed(res.body)
            if #list == 0 then
                log_error("NontonAnimeID: no stream in embed " .. job.embed)
            end
            for _, src in ipairs(list) do
                local file = type(src.file) == "string" and URLS.unescapeSlashes(src.file) or ""
                if file:find("^https?://") then
                    if isOkRu(file) then
                        -- Страница ok.ru — не медиа: резолвим её через либу okru.
                        if not seenOkru[file] then
                            seenOkru[file] = true
                            okruJobs[#okruJobs + 1] = { url = file, label = job.label }
                        end
                    elseif URLS.hostOf(file):find("rpmvip", 1, true) then
                        -- RPM v5 (Streamku): страница-плеер, API резолв в конце.
                        if not seenRpm[file] then
                            seenRpm[file] = true
                            rpmJobs[#rpmJobs + 1] = { url = file, label = job.label }
                        end
                    elseif not seenSource[file] then
                        seenSource[file] = true
                        local quality = job.label or ""
                        if type(src.label) == "string" and src.label ~= ""
                            and src.label:upper() ~= "AUTO" and src.label ~= quality then
                            quality = quality ~= "" and (quality .. " · " .. src.label) or src.label
                        end
                        local source = {
                            url     = file,
                            quality = quality ~= "" and quality or "Stream",
                            headers = { ["Referer"] = EMBED_REFERER },
                        }
                        local mime = streamMime(file, src.type)
                        if mime then source.mime = mime end
                        sources[#sources + 1] = source
                    end
                end
            end
        else
            local code = type(res) == "table" and res.code or "?"
            log_error("NontonAnimeID: embed request failed (HTTP " .. tostring(code) .. ") " .. job.embed)
        end
    end

    if #okruJobs > 0 then
        local okruRequests = {}
        for i, job in ipairs(okruJobs) do
            okruRequests[i] = {
                url = job.url,
                timeout = BATCH_TIMEOUT,
                headers = { ["Referer"] = OKRU_REFERER },
            }
        end
        local okruResponses = http_get_batch(okruRequests, {
            timeout = BATCH_TIMEOUT,
            headers = { ["Referer"] = OKRU_REFERER },
        })
        if type(okruResponses) ~= "table" then okruResponses = {} end
        for i, job in ipairs(okruJobs) do
            local res = okruResponses[i]
            if type(res) == "table" and res.success and type(res.body) == "string" then
                local list = OKRU.resolveOkRu(res.body)
                if type(list) ~= "table" or #list == 0 then
                    log_error("NontonAnimeID: okru: no streams in " .. job.url)
                else
                    for _, src in ipairs(list) do
                        local file = type(src.url) == "string" and URLS.unescapeSlashes(src.url) or ""
                        if file:find("^https?://") and not seenSource[file] then
                            seenSource[file] = true
                            local quality = job.label or ""
                            if type(src.name) == "string" and src.name ~= "" then
                                quality = quality ~= "" and (quality .. " · " .. src.name) or src.name
                            end
                            local source = {
                                url     = file,
                                quality = quality ~= "" and quality or "Stream",
                            }
                            if type(src.mime) == "string" and src.mime ~= "" then
                                source.mime = src.mime
                            end
                            local referer = type(src.referer) == "string" and src.referer ~= ""
                                and src.referer or OKRU_REFERER
                            source.headers = { ["Referer"] = referer }
                            sources[#sources + 1] = source
                        end
                    end
                end
            else
                local code = type(res) == "table" and res.code or "?"
                log_error("NontonAnimeID: okru request failed (HTTP " .. tostring(code) .. ") " .. job.url)
            end
        end
    end

    if #rpmJobs > 0 then
        local rpmRequests, rpmMetas = {}, {}
        for _, job in ipairs(rpmJobs) do
            local host, hash = RPMVIP.parseEmbedUrl(job.url)
            if host and hash then
                rpmRequests[#rpmRequests + 1] = {
                    url = RPMVIP.apiUrl(host, hash),
                    timeout = BATCH_TIMEOUT,
                    headers = RPMVIP.requestHeaders(host),
                }
                rpmMetas[#rpmMetas + 1] = { job = job, host = host }
            else
                log_error("NontonAnimeID: rpmvip: cannot parse embed URL " .. job.url)
            end
        end
        local rpmResponses = {}
        if #rpmRequests > 0 then
            local batch = http_get_batch(rpmRequests, { timeout = BATCH_TIMEOUT })
            if type(batch) == "table" then rpmResponses = batch end
        end
        for i, meta in ipairs(rpmMetas) do
            local job = meta.job
            local res = rpmResponses[i]
            if type(res) == "table" and res.success and type(res.body) == "string" then
                local url, err = RPMVIP.resolveJson(res.body)
                if url and not seenSource[url] then
                    seenSource[url] = true
                    local low = url:lower()
                    local source = {
                        url     = url,
                        quality = (type(job.label) == "string" and job.label ~= "" and job.label) or "Stream",
                        headers = { ["Referer"] = "https://" .. meta.host .. "/" },
                        mime    = low:find("%.m3u8") and "hls" or "mp4",
                    }
                    sources[#sources + 1] = source
                elseif not url then
                    log_error("NontonAnimeID: rpmvip: " .. tostring(err) .. " — " .. job.url)
                end
            else
                local code = type(res) == "table" and res.code or "?"
                log_error("NontonAnimeID: rpmvip request failed (HTTP " .. tostring(code) .. ") " .. job.url)
            end
        end
    end
    return sources
end
