-- Kuramanime (v21.kuramanime.bet).
-- Каталог — /anime?page=N (18 карточек .product__item, ссылка h5 a,
-- обложка .set-bg[data-setbg], рейтинг .ep, пагинация .product__pagination).
-- Поиск — /anime?search=<q>&page=N; фильтр — select#filterAnime (order_by,
-- value option = URL с order_by=..., строим /anime?order_by=<v>&page=N).
-- Книга — /anime/<id>/<slug>: .anime__details__title h3, .anime__details__pic
-- [data-setbg] / og:image, #synopsisField, .anime__details__widget (Status:,
-- Skor:), a[href*="/properties/genre/"], эпизоды в #episodeLists[data-content].
-- Эпизод — страница + app-config JS + check-episode + токен + POST на сервер:
-- source[src] → mp4/hls, iframe[src] → autoresolve (auto-модули хостеров).
-- Серверы — динамические #changeServer option (kuramadrive, kuramadrive-v2,
-- mega, doodstream/playmogo, filemoon/bysezejataos, streamwish/hgcloud,
-- filelions/morencius, rpmshare/streamp2p/rpmpub, vidguard, streamruby,
-- dailymotion). Неразрешённые — mime="embed" в конец.
-- Разведка и проверки — 2026-12-31 (live-прогоны эпизодов 5218/ep1 и 3999/ep1).
-- UNVERIFIED: mega:// и mime="embed" на устройстве, headless-резолв
-- doodstream/playmogo (CF), vidguard/listeamed и streamruby (не DEAD без
-- подтверждения браузером), rpmpub (API отвечает 404 {"ok":false}).

id           = "kuramanime"
name         = "Kuramanime"
version      = "1.0.1"
baseUrl      = "https://v21.kuramanime.bet/"
local SITE   = "https://v21.kuramanime.bet"
language     = "id"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/kuramanime.png"

local PAGE_TIMEOUT     = 15000
local CONFIG_TIMEOUT   = 10000
local POST_BUDGET_MS = 20000 -- os_time() returns epoch milliseconds

-- Protocol constant: static `authorization` value accepted by the episode
-- token endpoint. Confirmed in open-source clients ExtremeBoyGG/nonton-indo
-- (Kuramanime.kt authValue) and NimzzAI/NimStream (KuramanimeSource.kt).
-- If the site rotates it, the POST phase fails and the plugin falls back to
-- the initial episode sources (logged).
local AUTH_VALUE = "kJuHHkaqcBFXiGMHQf6bJw8YAyDcwGD8Ur"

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
local FETCH = tryLib("fetch")
local AUTO = tryLib("autoresolve")

local function ensureEngine()
    local missing = {}
    -- Engine APIs used by плагином и auto-модулями Kuramanime:
    -- url_encode/json_parse/os_time (токен/фильтры/диспетчер), unpack_packed
    -- (vidhide/hgcloud), base64_decode_bytes + md5 + aes_gcm_decrypt + pow_solve
    -- + get_user_agent (bysekoze).
    for _, name in ipairs({
        "url_encode", "json_parse", "os_time", "unpack_packed",
        "base64_decode_bytes", "md5", "aes_gcm_decrypt", "pow_solve",
        "get_user_agent",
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
    if not URLS or not FETCH or not AUTO then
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

local function decodeEntities(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"')
         :gsub("&#39;", "'"):gsub("&apos;", "'")
    s = s:gsub("&amp;", "&")
    return s
end

-- Ksoup returns "" for a missing attribute (never nil), so `attr("selected")`
-- cannot distinguish a missing flag from `<option selected>`. The option
-- tags are read from the select's inner HTML to see the real attribute.
local function selectedOptionValue(selectHtml)
    for tag in (selectHtml or ""):gmatch("<option%s*[^>]*>") do
        if tag:find("%sselected[%s=/>]") then
            local value = tag:match('value%s*=%s*"([^"]*)"')
                or tag:match("value%s*=%s*'([^']*)'")
                or tag:match("value%s*=%s*([^%s>]+)")
            if value and value ~= "" then return decodeEntities(value) end
        end
    end
    return nil
end

local function hostOf(url)
    return ((url or ""):match("^https?://([^/?#]+)") or ""):lower()
end

local function formatRating(text)
    if type(text) ~= "string" then return nil end
    local num = text:match("(%d+[%.,]%d+)") or text:match("(%d+)")
    if not num then return nil end
    local v = tonumber((num:gsub(",", ".")))
    if not v then return nil end
    return string.format("%.2f/10", v)
end

-- ============ Каталог, поиск, фильтры ============

local function collectCards(body)
    local items, seen = {}, {}
    if type(body) ~= "string" then return items end
    local function addItem(url, title, cover, epText, badges)
        if url == "" or title == "" or seen[url] then return end
        seen[url] = true
        local item = { title = title, url = url }
        if type(cover) == "string" and cover ~= "" then item.cover = absUrl(cover) end
        if type(epText) == "string" then
            local rating = formatRating(string_clean(epText))
            if rating then item.rating = rating end
        end
        if badges then
            if badges[1] then item.bottomLeftBadge = badges[1] end
            if badges[2] then item.bottomRightBadge = badges[2] end
        end
        items[#items + 1] = item
    end

    -- Desktop markup.
    for _, card in ipairs(html_select(body, ".product__item")) do
        local a = html_select_first(card.html, "h5 a")
            or html_select_first(card.html, 'a[href*="/anime/"]')
        if a then
            local href = a:attr("href") or a.href
            if type(href) == "string" then
                href = href:gsub("/episode/%d+/?$", "")
                local pic = html_select_first(card.html, ".set-bg")
                local ep = html_select_first(card.html, ".ep")
                local badges = {}
                for _, li in ipairs(html_select(card.html, ".product__item__text ul li")) do
                    local text = string_clean(html_text(li.html))
                    if text ~= "" then badges[#badges + 1] = text end
                end
                addItem(absUrl(href), string_clean(html_text(a.html)),
                    pic and pic:attr("data-setbg") or nil,
                    ep and html_text(ep.html) or nil, badges)
            end
        end
    end

    -- Mobile markup (the app's default mobile UA receives this layout):
    -- `<a href="/anime/..."><div class="product__sidebar__view__item set-bg">`.
    if #items == 0 then
        local anchors = html_select(body, "#animeList .filter__gallery > a")
        if #anchors == 0 then anchors = html_select(body, ".filter__gallery > a") end
        for _, a in ipairs(anchors) do
            local href = a:attr("href") or a.href
            if type(href) == "string" then
                href = href:gsub("/episode/%d+/?$", "")
                local titleEl = html_select_first(a.html, "h5.sidebar-title-h5")
                    or html_select_first(a.html, "h5")
                local title = titleEl and string_clean(html_text(titleEl.html)) or ""
                local pic = html_select_first(a.html, ".set-bg[data-setbg]")
                    or html_select_first(a.html, ".set-bg")
                local ep = html_select_first(a.html, ".ep")
                local viewEl = html_select_first(a.html, ".view")
                local statusEl = html_select_first(a.html, ".d-none")
                local badges = {}
                if viewEl then
                    local text = string_clean(html_text(viewEl.html))
                    if text ~= "" then badges[#badges + 1] = text end
                end
                if statusEl then
                    local text = string_clean(html_text(statusEl.html))
                    if text ~= "" then badges[#badges + 1] = text end
                end
                addItem(absUrl(href), title, pic and pic:attr("data-setbg") or nil,
                    ep and html_text(ep.html) or nil, badges)
            end
        end
    end
    return items
end

local function pagerHasNext(body, nextPage)
    if type(body) ~= "string" then return false end
    local pager = html_select_first(body, ".product__pagination")
    if pager then
        for _, a in ipairs(html_select(pager.html, "a")) do
            local href = a:attr("href") or a.href or ""
            href = decodeEntities(href)
            if href:match("[?&]page=" .. tostring(nextPage) .. "$")
                or href:find("[?&]page=" .. tostring(nextPage) .. "&", 1) then
                return true
            end
        end
        return false
    end
    return #collectCards(body) >= 18
end

function getCatalogList(index)
    ensureEngine()
    index = tonumber(index) or 0
    local page = index + 1
    local body = fetchPage(SITE .. "/anime?page=" .. page)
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
    local url = SITE .. "/anime?search=" .. url_encode(query) .. "&page=" .. page
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = collectCards(body), hasNext = pagerHasNext(body, page + 1) }
end

local _filterCache = nil

function getFilterList()
    ensureEngine()
    if _filterCache then return _filterCache end
    local body = fetchPage(SITE .. "/anime")
    if not body then return {} end
    local select = html_select_first(body, "select#filterAnime")
    local options, seen = {}, {}
    local defaultValue = nil
    if select then
        local selectedRaw = selectedOptionValue(select.html)
        local selectedOrder = nil
        if selectedRaw then
            selectedOrder = selectedRaw:match("[?&]order_by=([^&#]+)")
                or selectedRaw:match("^([%w_-]+)$")
        end
        for _, opt in ipairs(html_select(select.html, "option")) do
            local raw = opt:attr("value") or ""
            local value = raw:match("[?&]order_by=([^&#]+)")
            if not value then value = raw:match("^([%w_-]+)$") end
            local label = string_clean(html_text(opt.html))
            if value and value ~= "" and label ~= "" and not seen[value] then
                seen[value] = true
                options[#options + 1] = { value = value, label = label }
                if selectedOrder and value == selectedOrder then
                    defaultValue = value
                end
            end
        end
    end
    if #options == 0 then
        log_error("Kuramanime: filter select#filterAnime not parsed")
        return {}
    end
    if not defaultValue or not seen[defaultValue] then
        defaultValue = options[1].value
    end
    _filterCache = {
        {
            type = "select",
            key = "order_by",
            label = "Urutan",
            defaultValue = defaultValue,
            options = options,
        },
    }
    return _filterCache
end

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
    local page = index + 1
    local order = firstValue(filters.order_by)
    local url = SITE .. "/anime?"
    if order ~= "" then url = url .. "order_by=" .. url_encode(order) .. "&" end
    url = url .. "page=" .. page
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = collectCards(body), hasNext = pagerHasNext(body, page + 1) }
end

-- ============ Страница книги ============

function getBookTitle(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".anime__details__title h3")
    if not el then return nil end
    local title = string_clean(html_text(el.html))
    if title == "" then return nil end
    return title
end

function getBookCoverImageUrl(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local cover = html_attr(body, ".anime__details__pic[data-setbg]", "data-setbg")
    if type(cover) ~= "string" or cover == "" then
        cover = html_attr(body, "meta[property='og:image']", "content")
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
    local el = html_select_first(body, "#synopsisField")
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    text = text:gsub("%s*LIHAT%s+SEMUA.*$", "")
    text = string_trim(text)
    if text == "" then return nil end
    return text
end

function getBookStatus(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local widget = html_select_first(body, ".anime__details__widget")
    if not widget then return nil end
    local row = widget.html:match("Status:%s*</span>.-<div[^>]->(.-)</div>")
    if not row then return nil end
    local raw = string_clean(html_text(row))
    if raw == "" then return nil end
    if raw:find("Sedang Tayang", 1, true) then return "Ongoing" end
    if raw:find("Selesai Tayang", 1, true) then return "Completed" end
    if raw:find("Selesai", 1, true) then return "Completed" end
    return raw
end

function getBookRating(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local rating = nil
    local el = html_select_first(body, ".anime__details__pic .ep")
    if el then rating = formatRating(string_clean(html_text(el.html))) end
    if not rating then
        local widget = html_select_first(body, ".anime__details__widget")
        if widget then
            local text = string_clean(html_text(widget.html))
            local after = text:match("Skor:%s*([%d%.,]+)")
            if after then rating = formatRating(after) end
        end
    end
    return rating
end

function getBookGenres(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local out, seen = {}, {}
    for _, a in ipairs(html_select(body, 'a[href*="/properties/genre/"]')) do
        local g = string_clean(html_text(a.html)):gsub("[,%s]+$", "")
        if g ~= "" and not seen[g] then
            seen[g] = true
            out[#out + 1] = g
        end
    end
    return out
end

local function chapterContent(body, selectorId)
    local raw = body:match('id="' .. selectorId .. '"[^>]-data%-content="([^"]*)"')
        or body:match("id='" .. selectorId .. "'[^>]-data%-content='([^']*)'")
    if not raw then
        raw = html_attr(body, "#" .. selectorId, "data-content")
    end
    if type(raw) ~= "string" or raw == "" then return nil end
    return decodeEntities(raw)
end

function getChapterList(bookUrl)
    ensureEngine()
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local content = chapterContent(body, "episodeLists")
        or chapterContent(body, "episodeBatchLists")
        or body
    local rows, seen = {}, {}
    for href in content:gmatch("href%s*=%s*['\"]([^'\"]+)['\"]") do
        local n = tonumber(href:match("/episode/(%d+)"))
        if n then
            local url = absUrl(href)
            if url ~= "" and not seen[url] then
                seen[url] = true
                rows[#rows + 1] = { title = "Episode " .. tostring(n), url = url, num = n, idx = #rows + 1 }
            end
        end
    end
    table.sort(rows, function(x, y)
        if x.num ~= y.num then return x.num < y.num end
        return x.idx < y.idx
    end)
    local out = {}
    for _, r in ipairs(rows) do out[#out + 1] = { title = r.title, url = r.url } end
    return out
end

-- ============ Потоки эпизода ============

local function streamGroup(s)
    if type(s.url) == "string" and s.url:find("^mega://") then return 2 end
    if s.mime == "embed" then return 3 end
    if type(s.url) == "string" and s.url:find("^https?://") then return 1 end
    return 3
end

local function cleanLabel(s)
    s = string_clean(s or "")
    s = s:gsub("%s*—.*$", "")
    return string_trim(s)
end

local function sourceMime(url, typeAttr)
    local t = typeAttr and tostring(typeAttr):lower() or ""
    if t:find("mpegurl", 1, true) or t:find("m3u8", 1, true) then return "hls" end
    if t:find("mp4", 1, true) then return "mp4" end
    local low = (url or ""):lower()
    if low:find("%.m3u8") then return "hls" end
    if low:find("%.mp4") then return "mp4" end
    return nil
end

local function parseSourceEls(html)
    local out = {}
    if type(html) ~= "string" or html == "" then return out end
    for _, el in ipairs(html_select(html, "source")) do
        local src = el:attr("src") or el.src
        if type(src) == "string" and src ~= "" then
            out[#out + 1] = {
                src = decodeEntities(src),
                type = el:attr("type"),
                size = el:attr("size"),
            }
        end
    end
    return out
end

local function parseIframeEls(html)
    local out = {}
    if type(html) ~= "string" or html == "" then return out end
    for _, el in ipairs(html_select(html, "iframe")) do
        local src = el:attr("src") or el.src
        if type(src) == "string" and src ~= "" then
            out[#out + 1] = decodeEntities(src)
        end
    end
    return out
end

local function randAlnum(n)
    local chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    local t = {}
    for i = 1, n do
        local k = math.random(1, #chars)
        t[i] = chars:sub(k, k)
    end
    return table.concat(t)
end

local function jsKey(js, key)
    local v = js:match(key .. "%s*:%s*'([^']+)'")
    if not v then v = js:match(key .. '%s*:%s*"([^"]+)"') end
    if not v then v = js:match(key .. "%s*:%s*([%w_%./-]+)") end
    return v
end

function getVideoList(episodeUrl)
    ensureEngine()
    local r = http_get(episodeUrl, { timeout = PAGE_TIMEOUT })
    if not r or not r.success then
        log_error("Kuramanime: episode request failed (HTTP " ..
            tostring(r and r.code) .. ") " .. tostring(episodeUrl))
        return {}
    end
    local page = type(r.body) == "string" and r.body or ""

    local csrf = html_attr(page, "meta[name='csrf-token']", "content")
    if type(csrf) ~= "string" or csrf == "" then
        csrf = page:match('name="csrf%-token"%s+content="([^"]+)"')
            or page:match('content="([^"]+)"%s+name="csrf%-token"')
    end
    local kk = page:match('data%-kk="([^"]+)"') or page:match("data%-kk='([^']+)'")
    local checkEp = html_attr(page, "#checkEp", "value")
    if type(checkEp) ~= "string" or checkEp == "" then
        checkEp = page:match('id="checkEp"[^>]-value="([^"]+)"')
    end
    if type(checkEp) == "string" and checkEp ~= "" then checkEp = absUrl(checkEp) end

    local servers = {}
    local serverSel = html_select_first(page, "#changeServer")
    if serverSel then
        local selectedServer = selectedOptionValue(serverSel.html)
        for _, opt in ipairs(html_select(serverSel.html, "option")) do
            local value = opt:attr("value") or ""
            if value ~= "" then
                servers[#servers + 1] = {
                    value = value,
                    label = cleanLabel(html_text(opt.html)),
                    selected = selectedServer ~= nil and value == selectedServer,
                }
            end
        end
    end

    local initialSources = parseSourceEls(page)
    local initialIframes = parseIframeEls(page)
    local initialHasContent = #initialSources > 0 or #initialIframes > 0

    local direct = {}
    local iframeEntries = {}
    local seenIframe = {}
    local initialAdded = false

    local function pushSource(list, rawUrl, base, label, typeAttr, size)
        local url = absUrl(rawUrl)
        if url == "" then return end
        local mime = sourceMime(url, typeAttr)
        if not mime then
            log_error("Kuramanime: unsupported source type " .. tostring(typeAttr) .. " — " .. url)
            return
        end
        if list.seen[url] then return end
        list.seen[url] = true
        local q = label ~= "" and label or "default"
        if size and tostring(size) ~= "" then
            local sz = tostring(size):gsub("%s+", "")
            if sz:match("^%d+$") then sz = sz .. "p" end
            q = q .. " · " .. sz
        end
        list[#list + 1] = { url = url, quality = q, mime = mime }
    end
    direct.seen = {}

    local function collectResponse(html, label, base)
        for _, s in ipairs(parseSourceEls(html)) do
            pushSource(direct, s.src, base, label, s.type, s.size)
        end
        for _, src in ipairs(parseIframeEls(html)) do
            local u = absUrl(src)
            if u ~= "" and not seenIframe[u] then
                seenIframe[u] = true
                iframeEntries[#iframeEntries + 1] = { url = u, label = label }
            end
        end
    end

    local function addInitialWithLabel(label)
        if initialAdded then return end
        initialAdded = true
        for _, s in ipairs(initialSources) do
            pushSource(direct, s.src, episodeUrl, label, s.type, s.size)
        end
        for _, src in ipairs(initialIframes) do
            local u = absUrl(src)
            if u ~= "" and not seenIframe[u] then
                seenIframe[u] = true
                iframeEntries[#iframeEntries + 1] = { url = u, label = label }
            end
        end
    end

    local function failFlow(context)
        log_error("Kuramanime: token flow failed (" .. context .. ") — " .. tostring(episodeUrl))
        if not initialAdded and initialHasContent then
            addInitialWithLabel("default")
        end
    end

    if not csrf or csrf == "" or not kk or kk == "" then
        failFlow("missing csrf-token or data-kk")
    else
        local jsResp = http_get(SITE .. "/assets/js/" .. kk .. ".js", { timeout = CONFIG_TIMEOUT })
        local js = (jsResp and jsResp.success and type(jsResp.body) == "string") and jsResp.body or ""
        local conf = {}
        for _, k in ipairs({
            "MIX_PREFIX_AUTH_ROUTE_PARAM", "MIX_AUTH_ROUTE_PARAM", "MIX_AUTH_KEY",
            "MIX_AUTH_TOKEN", "MIX_PAGE_TOKEN_KEY", "MIX_STREAM_SERVER_KEY",
        }) do
            conf[k] = jsKey(js, k)
        end
        local confOk = true
        for _, k in ipairs({
            "MIX_PREFIX_AUTH_ROUTE_PARAM", "MIX_AUTH_ROUTE_PARAM", "MIX_AUTH_KEY",
            "MIX_AUTH_TOKEN", "MIX_PAGE_TOKEN_KEY", "MIX_STREAM_SERVER_KEY",
        }) do
            if type(conf[k]) ~= "string" or conf[k] == "" then confOk = false end
        end
        if not confOk then
            failFlow("app-config keys missing")
        else
            local pageNum = 1
            if checkEp and checkEp ~= "" then
                local cr = http_get(checkEp, {
                    timeout = CONFIG_TIMEOUT,
                    headers = {
                        ["X-Requested-With"] = "XMLHttpRequest",
                        ["Referer"] = episodeUrl,
                    },
                })
                if cr and cr.success and type(cr.body) == "string" then
                    pageNum = tonumber(cr.body:match("%d+")) or 1
                else
                    log_error("Kuramanime: check-episode failed (HTTP " ..
                        tostring(cr and cr.code) .. ") — default page 1")
                end
            end

            local prefix = conf.MIX_PREFIX_AUTH_ROUTE_PARAM:gsub("^/+", ""):gsub("/+$", "")
            local route = conf.MIX_AUTH_ROUTE_PARAM:gsub("^/+", "")
            local authUrl = SITE .. "/" .. (prefix ~= "" and (prefix .. "/") or "") .. route
            local tr = http_get(authUrl, {
                timeout = CONFIG_TIMEOUT,
                headers = {
                    ["X-Fuck-ID"] = conf.MIX_AUTH_KEY .. ":" .. conf.MIX_AUTH_TOKEN,
                    ["X-Request-ID"] = randAlnum(6),
                    ["X-Request-Index"] = "0",
                    ["X-Requested-With"] = "XMLHttpRequest",
                    ["Referer"] = episodeUrl,
                },
            })
            local token = nil
            if tr and tr.success and type(tr.body) == "string" then
                local raw = string_trim(tr.body)
                if raw:sub(1, 1) == "{" then
                    local ok, data = pcall(json_parse, raw)
                    if ok and type(data) == "table" and type(data.token) == "string" then
                        token = data.token
                    end
                else
                    token = raw:match('^"([^"]+)"') or raw
                end
            end
            if not token or token == "" then
                failFlow("token request failed (HTTP " .. tostring(tr and tr.code) .. ")")
            else
                local phaseStart = os_time()
                local selectedAdded = false
                for _, srv in ipairs(servers) do
                    local label = srv.label ~= "" and srv.label or srv.value
                    if srv.selected and initialHasContent then
                        addInitialWithLabel(label)
                        selectedAdded = true
                    else
                        if os_time() - phaseStart > POST_BUDGET_MS then
                            log_error("Kuramanime: POST budget 20s exceeded, stopping at server " ..
                                tostring(srv.value))
                            break
                        end
                        local postUrl = episodeUrl
                            .. "?" .. url_encode(conf.MIX_PAGE_TOKEN_KEY) .. "=" .. url_encode(token)
                            .. "&" .. url_encode(conf.MIX_STREAM_SERVER_KEY) .. "=" .. url_encode(srv.value)
                            .. "&page=" .. tostring(pageNum)
                        local okPost, pr = pcall(http_post, postUrl,
                            "authorization=" .. AUTH_VALUE, {
                            headers = {
                                ["X-CSRF-TOKEN"] = csrf,
                                ["X-Requested-With"] = "XMLHttpRequest",
                                ["Origin"] = SITE,
                                ["Referer"] = episodeUrl,
                                ["Content-Type"] = "application/x-www-form-urlencoded",
                            },
                        })
                        if not okPost or type(pr) ~= "table" or not pr.success then
                            local code = type(pr) == "table" and pr.code or pr
                            log_error("Kuramanime: POST failed for server " ..
                                tostring(srv.value) .. " (HTTP " .. tostring(code) .. ")")
                        else
                            collectResponse(type(pr.body) == "string" and pr.body or "", label, episodeUrl)
                        end
                    end
                end
                if initialHasContent and not initialAdded and not selectedAdded then
                    addInitialWithLabel("default")
                end
            end
        end
    end

    local resolved, unresolved = {}, {}
    if #iframeEntries > 0 then
        resolved, unresolved = AUTO.resolveAll(iframeEntries, {
            referer = baseUrl,
            timeout = PAGE_TIMEOUT,
        })
    end

    local all, seenUrl = {}, {}
    local function add(s)
        if type(s) ~= "table" or type(s.url) ~= "string" or s.url == "" then return end
        if seenUrl[s.url] then return end
        seenUrl[s.url] = true
        all[#all + 1] = s
    end
    for _, s in ipairs(direct) do add(s) end
    if type(resolved) == "table" then
        for _, item in ipairs(resolved) do
            local quality = type(item.quality) == "string" and item.quality or ""
            local resolver = type(item.resolver) == "string" and item.resolver or ""
            if resolver ~= "" and not quality:lower():find(resolver:lower(), 1, true) then
                quality = quality ~= "" and (quality .. " · " .. resolver) or resolver
            end
            add({
                url = item.url,
                quality = quality,
                mime = item.mime,
                headers = item.headers,
                resolver = resolver,
            })
        end
    end
    if type(unresolved) == "table" then
        for _, item in ipairs(unresolved) do
            local label = type(item.label) == "string" and item.label or ""
            local host = hostOf(item.url)
            local quality = label
            if host ~= "" then
                quality = label ~= "" and (label .. " · " .. host) or host
            end
            if quality == "" then quality = "embed" end
            add({ url = item.url, quality = quality, mime = "embed" })
        end
    end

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
            url = s.url,
            quality = s.quality,
            mime = s.mime,
            headers = s.headers,
        }
    end
    if #out == 0 then
        log_error("Kuramanime: no streams resolved for " .. tostring(episodeUrl))
    end
    return out
end
