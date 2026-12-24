-- =====================================================================
-- Plugin: SoloLatino (content_type = "video")
-- Base URL: https://sololatino.net
--
-- Laravel site: catalog /peliculas /series /animes /doramas (cards div.card),
-- search /buscar?q=. Movie detail /pelicula/<slug>, series /serie/<slug>
-- with episodes /serie/<slug>/temporada-N/episodio-M.
--
-- Player chain (verified live 2026-12-07 through the tester, movie + series):
--   1. the page carries button[data-player-token] (encrypted Laravel payload);
--   2. POST /api/player-url {"t": token} with
--      X-SL-Render = first 16 hex of sha256(token .. ":" .. floor(now/60000)
--      .. ":sololatino_render_shield_2026")   (hash from app.js _slH/_slP)
--      -> {"url":"https://player.pelisserieshoy.com/video/<id>?et=...", "type":"iframe"};
--      the endpoint rate-limits hard (HTTP 429 after ~20 calls/min).
--   3. embed69 page: the server list is plain `li[data-url]` (2026-12-07; the
--      old `dataLink` AES-CBC list still ships on the plugins' own /vidurl/
--      pages). Older wrappers are /f/<id>; the API now returns /video/<id>, so
--      canonicalPlayer() accepts both.
-- Older player wrappers (player.pelisserieshoy.com/f/<id>?et=...) are the same
-- embed69 page but 302 to google.com when opened as a top-level document, and
-- their /s.php sits behind Cloudflare. canonicalPlayer() rewrites every /f/ or
-- /video/ wrapper to https://embed69.org/f/<id>, so the plugin never requests
-- the wrapper (the engine's CF WebView used to land on google.com there). The
-- server list goes through libs/embeds; a signed master is collapsed to its
-- best media playlist so token-bearing segment URIs survive (concreteVariant).
-- The /s.php protocol remains only as a fallback for pages without dataLink and
-- is UNVERIFIED.
-- =====================================================================

id           = "sololatino"
name         = "SoloLatino"
version      = "1.0.2"
baseUrl      = "https://sololatino.net"
language     = "es"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/sololatino.png"
search_filters = true

local PAGE_TIMEOUT  = 15000
local EMBED_TIMEOUT = 20000

local SECTIONS = { peliculas = true, series = true, animes = true, doramas = true }

-- Pages carrying query parameters answer 403 without browser navigation headers.
local PAGE_HEADERS = {
    ["Sec-Fetch-Dest"] = "document",
    ["Sec-Fetch-Mode"] = "navigate",
    ["Sec-Fetch-Site"] = "same-origin",
}

local GENRE_LIST = {
    { "accion", "Acción" }, { "animacion", "Animación" }, { "anime", "Anime" },
    { "aventura", "Aventura" }, { "belica", "Bélica" }, { "ciencia-ficcion", "Ciencia Ficción" },
    { "comedia", "Comedia" }, { "crimen", "Crimen" }, { "documental", "Documental" },
    { "drama", "Drama" }, { "familia", "Familia" }, { "fantasia", "Fantasía" },
    { "historia", "Historia" }, { "misterio", "Misterio" }, { "musica", "Música" },
    { "romance", "Romance" }, { "suspense", "Suspense" }, { "terror", "Terror" },
    { "western", "Western" },
}
local GENRE_SET = {}
for _, g in ipairs(GENRE_LIST) do GENRE_SET[g[1]] = true end

local PLATFORM_LIST = {
    { "netflix", "Netflix" }, { "amazon-prime-video", "Amazon Prime Video" },
    { "tokyo-mx", "Tokyo Mx" }, { "disney", "Disney+" }, { "apple-tv", "Apple TV+" },
    { "tv-tokyo", "Tv Tokyo" }, { "at-x", "At-X" }, { "hbo-max", "HBO Max" },
    { "hbo", "HBO" }, { "bs11", "Bs11" }, { "nbc", "Nbc" }, { "hulu", "Hulu" },
}
local PLATFORM_SET = {}
for _, p in ipairs(PLATFORM_LIST) do PLATFORM_SET[p[1]] = true end

local SORT_OPTIONS = {
    { "updated",  "Más recientes" },
    { "popular",  "Más populares" },
    { "rating",   "Mejor nota" },
    { "az",       "A-Z" },
    { "año-desc", "Año: nuevo a viejo" },
    { "año-asc",  "Año: viejo a nuevo" },
    { "za",       "Z-A" },
}
local SORT_SET = {}
for _, s in ipairs(SORT_OPTIONS) do SORT_SET[s[1]] = true end

local PLATFORM_ORDEN = {
    updated = "recientes", popular = "popularidad", rating = "nota",
    az = "az", ["año-desc"] = "año-desc", ["año-asc"] = "año-asc", za = "za",
}

local RATING_OPTIONS = {
    { "0", "Todas" }, { "9", "★ 9+ Obra maestra" }, { "8", "★ 8+ Excelente" },
    { "7", "★ 7+ Muy buena" }, { "6", "★ 6+ Buena" }, { "5", "★ 5+ Regular" },
}
local RATING_SET = {}
for _, r in ipairs(RATING_OPTIONS) do RATING_SET[r[1]] = true end

local function validYear(y)
    if y == "0" then return true end
    local n = tonumber(y)
    return y:match("^%d%d%d%d$") ~= nil and n ~= nil and n >= 1925 and n <= 2026
end

local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(name)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, name)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local URLS  = tryLib("urls")
local EMBS  = tryLib("embeds")
local FETCH = tryLib("fetch")
local CAT   = tryLib("catalog")

local function ensureLibs()
    if not HAS_LIBS or not URLS or not EMBS or not FETCH or not CAT then
        show_error("Bibliotecas no cargadas", "Abra la pantalla de extensiones y pulse actualizar; después reinicie la aplicación. " .. (libErr or ""))
        error("Bibliotecas comunes no cargadas", 0)
    end
end

local function clean(s)
    if not s then return "" end
    return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function absUrl(href) return URLS.absUrl(baseUrl, href) end

-- =====================================================================
-- 32-bit FNV-1a without bitwise operators (LuaJ may lack bit32)
-- =====================================================================

local function xor32(a, b)
    local r, bit = 0, 1
    for _ = 1, 32 do
        local ab, bb = a % 2, b % 2
        if ab ~= bb then r = r + bit end
        a, b, bit = (a - ab) / 2, (b - bb) / 2, bit * 2
    end
    return r
end

local function mul32(a, b)
    local a0 = a % 65536
    local a1 = (a - a0) / 65536
    local b0 = b % 65536
    local b1 = (b - b0) / 65536
    local low = a0 * b0
    local mid = (a0 * b1 + a1 * b0) % 65536
    return (low + mid * 65536) % 4294967296
end

local function fnv1a(s)
    local h = 2166136261
    for i = 1, #s do
        h = xor32(h, s:byte(i))
        h = mul32(h, 16777619)
    end
    return string.format("%x", h)
end

local function hex(s)
    return (s:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- =====================================================================
-- Catalogue
-- =====================================================================

local function parseCards(body)
    local items = {}
    for _, card in ipairs(html_select(body, "div.card")) do
        local a = html_select_first(card.html, "a[href]")
        local href = a and (a.href ~= "" and a.href or a:attr("href"))
        local titleEl = html_select_first(card.html, ".card__caption .card__title") or html_select_first(card.html, ".card__title")
        local title = titleEl and clean(titleEl.text) or ""
        if href and title ~= "" then
            local img = html_select_first(card.html, "img.card__poster") or html_select_first(card.html, "img")
            local rating = card.html:match("card__rating[^>]*>%s*★%s*([%d%.]+)")
            items[#items + 1] = {
                title  = title,
                url    = absUrl(href),
                cover  = img and absUrl(img:attr("src") or img:attr("data-src") or "") or nil,
                rating = tonumber(rating),
            }
        end
    end
    return items
end

local function hasNextPage(body, page)
    return body:find("page=" .. (page + 1) .. "[^%d]") ~= nil
end

local function sectionPage(section, page, filters)
    filters = filters or {}
    local params = {}
    if filters.genre and filters.genre ~= "" then
        params[#params + 1] = "genero=" .. CAT.urlEncode(filters.genre)
    end
    if filters.year and filters.year ~= "0" then
        params[#params + 1] = CAT.urlEncode("año") .. "=" .. CAT.urlEncode(filters.year)
    end
    if filters.rating and filters.rating ~= "0" then
        params[#params + 1] = "nota=" .. CAT.urlEncode(filters.rating)
    end
    if filters.sort and filters.sort ~= "" then
        params[#params + 1] = "sort=" .. CAT.urlEncode(filters.sort)
    end
    params[#params + 1] = "page=" .. page
    local url = baseUrl .. "/" .. section .. "?" .. table.concat(params, "&")
    local body = FETCH.page(url, { timeout = PAGE_TIMEOUT, headers = PAGE_HEADERS })
    if not body then return {}, false end
    local items = parseCards(body)
    local hasNext = #items > 0 and hasNextPage(body, page)
    return items, hasNext
end

-- /red/<slug> accepts año/nota/orden only (no genero, no section).
local function platformPage(platform, page, filters)
    filters = filters or {}
    local params = {}
    local sort = filters.sort or "updated"
    local orden = PLATFORM_ORDEN[sort] or "recientes"
    params[#params + 1] = "orden=" .. CAT.urlEncode(orden)
    if filters.year and filters.year ~= "0" then
        params[#params + 1] = CAT.urlEncode("año") .. "=" .. CAT.urlEncode(filters.year)
    end
    if filters.rating and filters.rating ~= "0" then
        params[#params + 1] = "nota=" .. CAT.urlEncode(filters.rating)
    end
    params[#params + 1] = "page=" .. page
    local url = baseUrl .. "/red/" .. platform .. "?" .. table.concat(params, "&")
    local body = FETCH.page(url, { timeout = PAGE_TIMEOUT, headers = PAGE_HEADERS })
    if not body then return {}, false end
    local items = parseCards(body)
    local hasNext = #items > 0 and hasNextPage(body, page)
    return items, hasNext
end

local function searchPage(query, page)
    local url = baseUrl .. "/buscar?q=" .. CAT.urlEncode(query)
    if page > 1 then url = url .. "&page=" .. page end
    local body = FETCH.page(url, { timeout = PAGE_TIMEOUT, headers = PAGE_HEADERS })
    if not body then return {}, false end
    local items = parseCards(body)
    return items, #items > 0 and hasNextPage(body, page)
end

function getCatalogList(index)
    ensureLibs()
    local items, hasNext = sectionPage("peliculas", CAT.nextIndex(index))
    return { items = items, hasNext = hasNext }
end

function getCatalogSearch(index, query)
    ensureLibs()
    if not query or query == "" then return { items = {}, hasNext = false } end
    local items, hasNext = searchPage(query, CAT.nextIndex(index))
    return { items = items, hasNext = hasNext }
end

function getFilterList()
    ensureLibs()
    local genreOptions = { { value = "", label = "Todos" } }
    for _, g in ipairs(GENRE_LIST) do
        genreOptions[#genreOptions + 1] = { value = g[1], label = g[2] }
    end
    local platformOptions = { { value = "", label = "Todas" } }
    for _, p in ipairs(PLATFORM_LIST) do
        platformOptions[#platformOptions + 1] = { value = p[1], label = p[2] }
    end
    local yearOptions = { { value = "0", label = "Todos" } }
    for y = 2026, 1925, -1 do
        yearOptions[#yearOptions + 1] = { value = tostring(y), label = tostring(y) }
    end
    local ratingOptions = {}
    for _, r in ipairs(RATING_OPTIONS) do
        ratingOptions[#ratingOptions + 1] = { value = r[1], label = r[2] }
    end
    local sortOptions = {}
    for _, s in ipairs(SORT_OPTIONS) do
        sortOptions[#sortOptions + 1] = { value = s[1], label = s[2] }
    end
    return {
        { type = "select", key = "section", label = "Sección", defaultValue = "peliculas",
          options = {
              { value = "peliculas", label = "Películas" },
              { value = "series",    label = "Series" },
              { value = "animes",    label = "Animes" },
              { value = "doramas",   label = "Doramas" },
          } },
        { type = "select", key = "genre", label = "Género", defaultValue = "", options = genreOptions },
        { type = "select", key = "platform", label = "Plataforma", defaultValue = "", options = platformOptions },
        { type = "select", key = "year", label = "Año", defaultValue = "0", options = yearOptions },
        { type = "select", key = "rating", label = "Nota", defaultValue = "0", options = ratingOptions },
        { type = "select", key = "sort", label = "Orden", defaultValue = "updated", options = sortOptions },
    }
end

function getCatalogFiltered(index, filters)
    ensureLibs()
    if type(filters) ~= "table" then filters = {} end
    local section = filters["section"] or "peliculas"
    if not SECTIONS[section] then section = "peliculas" end

    local q = filters["_query"]
    if type(q) == "table" then q = q[1] end

    local genre = filters["genre"] or ""
    if not GENRE_SET[genre] then genre = "" end
    local platform = filters["platform"] or ""
    if not PLATFORM_SET[platform] then platform = "" end
    local year = tostring(filters["year"] or "0")
    if not validYear(year) then year = "0" end
    local rating = tostring(filters["rating"] or "0")
    if not RATING_SET[rating] then rating = "0" end
    local sort = filters["sort"] or "updated"
    if not SORT_SET[sort] then sort = "updated" end

    local page = CAT.nextIndex(index)
    local items, hasNext
    if type(q) == "string" and q ~= "" then
        items, hasNext = searchPage(q, page)
    elseif platform ~= "" then
        items, hasNext = platformPage(platform, page, { year = year, rating = rating, sort = sort })
    else
        items, hasNext = sectionPage(section, page, { genre = genre, year = year, rating = rating, sort = sort })
    end
    return { items = items, hasNext = hasNext }
end

-- =====================================================================
-- Book details
-- =====================================================================

function getBookTitle(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return nil end
    local el = html_select_first(body, "h1")
    return el and clean(el.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return nil end
    -- og:image is the wide backdrop (w780/w1280) and the app shows it as the
    -- poster, so the cover visibly changes from the catalogue card. The real
    -- portrait poster is the w500 image in the page's JSON-LD (same as cards).
    local cover = body:match('"image"%s*:%s*"(https://image%.tmdb%.org/[^"]+)"')
    if not cover then cover = html_attr(body, 'img[class*="w-44"]', "src") end
    if not cover or cover == "" then cover = html_attr(body, 'meta[property="og:image"]', "content") end
    return cover and cover ~= "" and absUrl(cover) or nil
end

function getBookDescription(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return nil end
    local el = html_select_first(body, 'p[class*="leading-relaxed"]')
    if el then
        local text = clean(el.text)
        if text ~= "" then return text end
    end
    local meta = body:match('<meta name="description" content="([^"]*)"')
    return meta and clean(meta) or nil
end

function getBookRating(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return nil end
    local r = body:match('"ratingValue"%s*:%s*([%d%.]+)')
    if not r then return nil end
    return "Rating: " .. r .. "/10"
end

function getBookGenres(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return {} end
    local out, seen = {}, {}
    for _, a in ipairs(html_select(body, 'a[href*="/genero/"]')) do
        local name = clean(a.text)
        if name ~= "" and not seen[name] then
            seen[name] = true
            out[#out + 1] = name
        end
    end
    return out
end

-- =====================================================================
-- Chapters
-- =====================================================================

function getChapterList(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return {} end

    local chapters, seen = {}, {}
    for _, a in ipairs(html_select(body, 'a[href*="/temporada-"]')) do
        local href = a.href
        if not href or href == "" then href = a:attr("href") end
        local season, episode = tostring(href):match("/temporada%-(%d+)/episodio%-(%d+)")
        if season then
            local key = season .. "-" .. episode
            if not seen[key] then
                seen[key] = true
                chapters[#chapters + 1] = {
                    title  = "Temporada " .. season .. " Episodio " .. episode,
                    url    = absUrl(href),
                    volume = "Temporada " .. season,
                    s = tonumber(season), e = tonumber(episode),
                }
            end
        end
    end

    if #chapters == 0 then
        return { { title = "Película", url = bookUrl } }
    end

    table.sort(chapters, function(x, y)
        if x.s ~= y.s then return x.s < y.s end
        return x.e < y.e
    end)
    for _, c in ipairs(chapters) do c.s, c.e = nil, nil end
    return chapters
end

-- =====================================================================
-- Players
-- =====================================================================

-- POST /api/player-url for one page token -> player URL or nil
local function resolvePlayerUrl(token, referer)
    local minute = math.floor(os_time() / 60000)
    local render = hex(sha256(token .. ":" .. tostring(minute) .. ":sololatino_render_shield_2026")):sub(1, 16)
    local res = http_post(baseUrl .. "/api/player-url", json_encode({ t = token }), {
        headers = {
            ["X-SL-Render"]      = render,
            ["X-Requested-With"] = "XMLHttpRequest",
            ["Accept"]           = "application/json",
            ["Origin"]           = baseUrl,
            ["Referer"]          = referer,
        },
    })
    if not res.success then
        log_error("SoloLatino: player-url -> HTTP " .. tostring(res.code))
        return nil
    end
    local data = json_parse(res.body)
    if type(data) ~= "table" then return nil end
    return data.url
end

-- embed69 dataLink blob -> embed URLs (AES-CBC, key = sha256(challenge+salt))
local function decryptLinks(body)
    local jsonText = body:match("let dataLink%s*=%s*(%[.-%]);")
    if not jsonText then return {} end
    local challenge = body:match("LINK_CHALLENGE%s*=%s*'([^']+)'")
    local salt = body:match("LINK_SALT%s*=%s*'([^']+)'")
    if not challenge or not salt then return {} end

    local key = sha256(challenge .. salt)
    if type(key) ~= "string" then return {} end
    local data = json_parse(jsonText)
    if type(data) ~= "table" then return {} end

    local links = {}
    for _, lang in ipairs(data) do
        for _, entry in ipairs(lang.sortedEmbeds or {}) do
            local link = entry.link
            if type(link) == "string" then
                local raw = base64_decode_bytes(link)
                if type(raw) == "string" and #raw > 16 then
                    -- aes_decrypt takes the base64 blob; the leading IV block decrypts to garbage
                    local plain = aes_decrypt(link, key, raw:sub(1, 16))
                    local url = type(plain) == "string" and plain:match("(https?://[^%s%z]+)")
                    if url then
                        links[#links + 1] = {
                            name = clean(entry.servername or ""),
                            url  = clean(url),
                            lang = clean(lang.video_language or ""),
                        }
                    end
                end
            end
        end
    end
    return links
end

-- Signed master -> its best media playlist (rebuilds a relative variant with the master query)
local function concreteVariant(url, headers)
    local master = http_get(url, { headers = headers, timeout = EMBED_TIMEOUT })
    if not master.success then return url end
    local query = url:match("%?([^#]+)")
    local best, bestBw, bw = nil, -1, 0
    for line in master.body:gmatch("[^\r\n]+") do
        if line:find("EXT-X-STREAM-INF", 1, true) then
            bw = tonumber(line:match("BANDWIDTH=(%d+)")) or 0
        elseif line ~= "" and line:sub(1, 1) ~= "#" then
            if bw > bestBw then best, bestBw = line, bw end
        end
    end
    if not best then return url end
    if not best:find("?", 1, true) and query then best = best .. "?" .. query end
    return URLS.absUrl(url, best)
end

-- embed69 dataLink page -> sources through the shared hoster dispatcher
local function embed69Sources(page, playerUrl)
    local embeds = decryptLinks(page)

    -- New embed69 layout: the server list is plain <li data-url> (no dataLink);
    -- the only encrypted payload left is on the plugins' own /vidurl pages.
    if #embeds == 0 then
        for _, li in ipairs(html_select(page, "li[data-url]")) do
            local url = li:attr("data-url")
            if url and url ~= "" and li:attr("data-download") ~= "1" then
                local nameEl = html_select_first(li.html, "span")
                embeds[#embeds + 1] = {
                    name = clean(nameEl and nameEl.text or ""),
                    url  = url,
                    lang = "",
                }
            end
        end
    end

    if #embeds == 0 then return {} end
    local urls = {}
    for i, emb in ipairs(embeds) do urls[i] = emb.url end
    local results = http_get_batch(urls, { timeout = EMBED_TIMEOUT })

    local sources, seen = {}, {}
    for i, emb in ipairs(embeds) do
        local res = results and results[i]
        local body = (res and res.success and res.body) or ""
        if body ~= "" then
            local ok, u, mime, ref = pcall(EMBS.extractFromEmbed, emb, body)
            if ok and u and not seen[u] then
                seen[u] = true
                -- ref == false: hoster needs no Referer (voe answers 400 to any).
                local headers = {}
                if ref ~= false then
                    headers["Referer"] = ref or URLS.origin(emb.url) or (baseUrl .. "/")
                end
                if u:find("%.m3u8") then
                    u = concreteVariant(u, headers)
                    mime = "hls"
                end
                local label = clean(emb.name)
                if emb.lang ~= "" then label = label .. " (" .. emb.lang .. ")" end
                sources[#sources + 1] = {
                    url     = u,
                    mime    = mime,
                    quality = label ~= "" and label or URLS.hostOf(emb.url),
                    headers = headers,
                }
            end
        end
    end
    return sources
end

-- Every /f/<id> wrapper (player.pelisserieshoy.com/f/<id>?et=...) is the same
-- embed69 page; the wrapper 302s to google.com when opened as a top-level
-- document (and its /s.php is Cloudflare-protected). The canonical
-- embed69.org host serves the same dataLink page without any of that.
local function canonicalPlayer(url)
    local id = url:match("/f/([%w%-]+)") or url:match("/video/([%w%-]+)")
    if id then return "https://embed69.org/f/" .. id end
    return url
end

-- /s.php protocol of the player page.
local function playerStreams(playerUrl, referer)
    local canonical = canonicalPlayer(playerUrl)
    local page = FETCH.page(canonical, {
        timeout = EMBED_TIMEOUT,
        headers = { ["Referer"] = referer, ["Sec-Fetch-Dest"] = "iframe" },
    })
    if not page then
        log_error("SoloLatino: player page blocked " .. playerUrl)
        return {}
    end

    local embed69 = embed69Sources(page, playerUrl)
    if #embed69 > 0 then return embed69 end

    local tok = page:match("const _t = '([0-9a-f]+)'")
    local qc = page:match('var _qc = "([^"]+)"')
    local qkText = page:match("_qk = %[([^%]]+)%]")
    if not tok or not qc or not qkText then
        log_error("SoloLatino: player page without _t/_qc/_qk " .. playerUrl)
        return {}
    end
    local p = {}
    for v in qkText:gmatch('"([^"]*)"') do p[#p + 1] = v end
    if #p < 4 then return {} end
    local qv = p[2] .. p[4] .. p[1] .. p[3]
    local tk = fnv1a(qv .. "|clk|" .. qc)

    local origin = (URLS.origin(canonical) or baseUrl):gsub("/$", "")
    local extra = "&rt=" .. CAT.urlEncode(qv) .. "&tk=" .. CAT.urlEncode(tk)
        .. "&ao=" .. CAT.urlEncode(baseUrl)

    local function post(extraBody)
        local r = http_post(origin .. "/s.php", extraBody .. extra, {
            headers = { ["Referer"] = canonical, ["Origin"] = origin },
        })
        if not r.success then return nil end
        return json_parse(r.body)
    end

    post("a=click&tok=" .. tok .. "&ts=1")
    local scan = post("a=1&tok=" .. tok)
    if type(scan) ~= "table" or type(scan.s) ~= "table" then
        log_error("SoloLatino: /s.php scan failed")
        return {}
    end

    local sources, seen = {}, {}
    for _, pair in ipairs(scan.s) do
        local label, serverId = clean(pair[1] or ""), pair[2]
        if serverId then
            local r = post("a=2&tok=" .. tok .. "&v=" .. CAT.urlEncode(serverId))
            if type(r) == "table" and r.u then
                local stream = origin .. "/p.php?url=" .. CAT.urlEncode(r.u)
                if r.sig and r.sig ~= "" then
                    stream = stream .. "&sig=" .. CAT.urlEncode(r.sig)
                end
                if not seen[stream] then
                    seen[stream] = true
                    sources[#sources + 1] = {
                        url     = stream,
                        mime    = "hls",
                        quality = label ~= "" and label or "Servidor",
                        headers = { ["Referer"] = origin .. "/" },
                    }
                end
            elseif type(r) == "table" and r.msg then
                log_info("SoloLatino: " .. label .. " -> " .. clean(r.msg))
            end
        end
    end
    return sources
end

function getVideoList(episodeUrl)
    ensureLibs()
    if rawget(_G, "sha256") == nil then
        show_error("Se requiere actualizar NoveLA", "Este complemento necesita sha256. Actualice la aplicación.")
        error("Se requiere una versión más reciente de la aplicación", 0)
    end

    local body = FETCH.page(episodeUrl, { timeout = PAGE_TIMEOUT })
    if not body then return {} end

    local sources, seen = {}, {}
    for _, btn in ipairs(html_select(body, "button[data-player-token]")) do
        local token = btn:attr("data-player-token")
        local label = clean(btn.text)
        if token and token ~= "" then
            local playerUrl = resolvePlayerUrl(token, episodeUrl)
            if playerUrl then
                for _, src in ipairs(playerStreams(playerUrl, episodeUrl)) do
                    if src.url and not seen[src.url] then
                        seen[src.url] = true
                        src.quality = label ~= "" and (label .. " · " .. src.quality) or src.quality
                        sources[#sources + 1] = src
                    end
                end
            end
        end
    end
    if #sources == 0 then
        log_error("SoloLatino: sin streams para " .. episodeUrl)
    end
    return sources
end
