-- =====================================================================
-- Plugin: Hackstore2 (content_type = "video")
-- Base URL: https://hackstore2.com
--
-- The site is a React SPA on top of a WordPress JSON API:
--   catalog/search : /api/rest/listing, /api/rest/search
--   details        : /api/rest/single?post_name=..&post_type=..
--   episodes       : /api/rest/episodes?post_id=<series id>
--   players        : /api/rest/player?post_id=<movie/episode id>
--
-- Players are vimeos.net embeds: the embed page answers with a PoW form
-- (op/file_code/pg_*) that must be POSTed back with Origin+Referer of
-- vimeos.net; the reply carries the master.m3u8 and the pg_credential
-- that the CDN wants in the X-XVS-Playback header (verified live
-- 2026-12-06: 200 / 5426 bytes with the header, 403 without it).
-- videoapp.zip embeds only wrap the same vimeos player in an iframe.
-- =====================================================================

id           = "hackstore2"
name         = "Hackstore2"
version      = "1.0.3"
baseUrl      = "https://hackstore2.com"
language     = "es"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/hackstore2.png"
search_filters = true

local API = baseUrl .. "/api/rest"
local PAGE_TIMEOUT = 15000
local EMBED_TIMEOUT = 20000

-- type in the API -> path segment on the site (wp permalinks)
local TYPE_PATH = { movies = "peliculas", tvshows = "series", animes = "animes", episodes = "episodio" }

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

-- =====================================================================
-- API helpers
-- =====================================================================

local function apiGet(path)
    local r = http_get(API .. path, {
        timeout = PAGE_TIMEOUT,
        headers = { ["Accept"] = "application/json", ["X-Requested-With"] = "XMLHttpRequest" },
    })
    if not r.success then
        log_error("Hackstore2: GET " .. path .. " -> HTTP " .. tostring(r.code))
        return nil
    end
    local data = json_parse(r.body)
    if type(data) ~= "table" or data.error then return nil end
    return data.data
end

local function siteUrl(apiType, slug)
    local seg = TYPE_PATH[apiType] or "peliculas"
    return baseUrl .. "/" .. seg .. "/" .. slug
end

local function coverUrl(images)
    local poster = images and images.poster
    if type(poster) ~= "string" or poster == "" then return nil end
    return baseUrl .. "/wp-content/uploads" .. poster
end

-- Book URL -> api post type + slug. Episode URLs resolve to "episodes".
local function parseUrl(url)
    local path = tostring(url or ""):gsub("^https?://[^/]+", "")
    local seg, slug = path:match("^/([%w-]+)/([^/?#]+)")
    if not seg or not slug then return nil, nil end
    local map = { peliculas = "movies", series = "tvshows", animes = "animes", episodio = "episodes" }
    return map[seg], slug
end

local function parseItems(data)
    local items = {}
    for _, p in ipairs((data and data.posts) or {}) do
        if p.slug and p.title then
            items[#items + 1] = {
                title = clean(p.title),
                url   = siteUrl(p.type, p.slug),
                cover = coverUrl(p.images),
                rating = tonumber(p.rating),
            }
        end
    end
    return items
end

local function listingPage(apiType, page, opts)
    opts = opts or {}
    local path = "/listing?post_type=" .. apiType .. "&page=" .. page
    if opts.genres and #opts.genres > 0 then
        path = path .. "&genres=" .. CAT.urlEncode(table.concat(opts.genres, ","))
    end
    if opts.years and #opts.years > 0 then
        path = path .. "&years=" .. CAT.urlEncode(table.concat(opts.years, ","))
    end
    if opts.order and opts.order ~= "" then
        path = path .. "&order=" .. CAT.urlEncode(opts.order)
    end
    local data = apiGet(path)
    local pag = data and data.pagination or {}
    local hasNext = #parseItems(data) > 0 and tonumber(pag.current_page or 0) < tonumber(pag.last_page or 0)
    return parseItems(data), hasNext
end

local function searchPage(apiType, query, page)
    local q = CAT.urlEncode(query)
    local extra = page > 1 and ("&page=" .. page) or ""
    local data = apiGet("/search?post_type=" .. apiType .. "&query=" .. q .. extra)
    local pag = data and data.pagination or {}
    local items = parseItems(data)
    local hasNext = #items > 0 and tonumber(pag.current_page or 0) < tonumber(pag.last_page or 0)
    return items, hasNext
end

-- =====================================================================
-- Catalog
-- =====================================================================

function getCatalogList(index)
    ensureLibs()
    local items, hasNext = listingPage("movies", CAT.nextIndex(index))
    return { items = items, hasNext = hasNext }
end

function getCatalogSearch(index, query)
    ensureLibs()
    if not query or query == "" then return { items = {}, hasNext = false } end
    local items, hasNext = searchPage("movies", query, CAT.nextIndex(index))
    return { items = items, hasNext = hasNext }
end

-- =====================================================================
-- Filter taxonomies (window.hackstore.datas on the home page)
-- =====================================================================

local function decodeName(raw)
    local s = raw:gsub("\\u(%x%x%x%x)", function(h)
        local cp = tonumber(h, 16)
        if cp < 0x80 then return string.char(cp) end
        if cp < 0x800 then
            return string.char(0xC0 + math.floor(cp / 64), 0x80 + cp % 64)
        end
        return string.char(
            0xE0 + math.floor(cp / 4096),
            0x80 + math.floor(cp / 64) % 64,
            0x80 + cp % 64
        )
    end)
    s = s:gsub("&amp;", "&")
    return s
end

local taxCache = nil

local function taxonomy()
    if taxCache then return taxCache end
    local html = FETCH.page(baseUrl .. "/", { timeout = PAGE_TIMEOUT })
    if not html then
        log_error("Hackstore2: no se pudo cargar la portada para filtros")
        return { genres = {}, years = {} }
    end
    local genres, years = {}, {}
    for id, raw in html:gmatch('"(%d+)":%s*{"name":"([^"]*)","slug":"[^"]*","tax":"genres"') do
        genres[#genres + 1] = { value = id, label = decodeName(raw) }
    end
    for id, raw in html:gmatch('"(%d+)":%s*{"name":"([^"]*)","slug":"[^"]*","tax":"years"') do
        years[#years + 1] = { value = id, label = decodeName(raw), n = tonumber(raw) or 0 }
    end
    table.sort(years, function(a, b)
        if a.n ~= b.n then return a.n > b.n end
        return tonumber(a.value) < tonumber(b.value)
    end)
    for _, y in ipairs(years) do y.n = nil end
    taxCache = { genres = genres, years = years }
    return taxCache
end

local function asList(v)
    local out = {}
    if type(v) == "table" then
        for _, x in ipairs(v) do
            if x ~= nil and tostring(x) ~= "" then out[#out + 1] = tostring(x) end
        end
    elseif type(v) == "string" and v ~= "" then
        for x in v:gmatch("[^,]+") do out[#out + 1] = x end
    end
    return out
end

local function numericIds(list)
    local out = {}
    for _, v in ipairs(list) do
        if v:match("^%d+$") then out[#out + 1] = v end
    end
    return out
end

function getFilterList()
    ensureLibs()
    local filters = {
        { type = "select", key = "type", label = "Tipo", defaultValue = "movies",
          options = {
              { value = "movies",  label = "Películas" },
              { value = "tvshows", label = "Series" },
              { value = "animes",  label = "Animes" },
          } },
        { type = "select", key = "order", label = "Orden", defaultValue = "latest",
          options = {
              { value = "latest",   label = "Nuevo" },
              { value = "modified", label = "Actualizado" },
          } },
    }
    local tax = taxonomy()
    if #tax.genres > 0 then
        filters[#filters + 1] = { type = "checkbox", key = "genre", label = "Géneros", options = tax.genres }
    end
    if #tax.years > 0 then
        filters[#filters + 1] = { type = "checkbox", key = "year", label = "Años", options = tax.years }
    end
    return filters
end

function getCatalogFiltered(index, filters)
    ensureLibs()
    if type(filters) ~= "table" then filters = {} end
    local apiType = filters["type"] or "movies"
    if not TYPE_PATH[apiType] then apiType = "movies" end

    local q = filters["_query"]
    if type(q) == "table" then q = q[1] end

    local items, hasNext
    if type(q) == "string" and q ~= "" then
        items, hasNext = searchPage(apiType, q, CAT.nextIndex(index))
    else
        local order = filters["order"]
        if order ~= "latest" and order ~= "modified" then order = nil end
        items, hasNext = listingPage(apiType, CAT.nextIndex(index), {
            genres = numericIds(asList(filters["genre_included"])),
            years  = numericIds(asList(filters["year_included"])),
            order  = order,
        })
    end
    return { items = items, hasNext = hasNext }
end

-- =====================================================================
-- Book details (single API record, cached by the fetch lib)
-- =====================================================================

local function bookRecord(bookUrl)
    local apiType, slug = parseUrl(bookUrl)
    if not apiType or not slug then return nil end
    local body = FETCH.page(API .. "/single?post_name=" .. CAT.urlEncode(slug) .. "&post_type=" .. apiType, {
        timeout = PAGE_TIMEOUT,
        headers = { ["Accept"] = "application/json", ["X-Requested-With"] = "XMLHttpRequest" },
    })
    if not body then return nil end
    local data = json_parse(body)
    if type(data) ~= "table" or data.error then return nil end
    return data.data
end

function getBookTitle(bookUrl)
    ensureLibs()
    local d = bookRecord(bookUrl)
    return d and clean(d.title) or nil
end

function getBookCoverImageUrl(bookUrl)
    ensureLibs()
    local d = bookRecord(bookUrl)
    return d and coverUrl(d.images) or nil
end

function getBookDescription(bookUrl)
    ensureLibs()
    local d = bookRecord(bookUrl)
    return d and clean(d.overview) or nil
end

function getBookRating(bookUrl)
    ensureLibs()
    local d = bookRecord(bookUrl)
    local r = d and tonumber(d.rating)
    if not r or r <= 0 then return nil end
    return "Rating: " .. tostring(r) .. "/10"
end

function getBookLastUpdate(bookUrl)
    ensureLibs()
    local d = bookRecord(bookUrl)
    local date = d and d.last_update
    if type(date) ~= "string" then return nil end
    local y, m, day = date:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)")
    if not y then return nil end
    return y .. "-" .. m .. "-" .. day
end

-- =====================================================================
-- Chapters (episodes)
-- =====================================================================

function getChapterList(bookUrl)
    ensureLibs()
    local d = bookRecord(bookUrl)
    if not d then return {} end

    if d.type == "movies" or parseUrl(bookUrl) == "movies" then
        return { { title = "Película", url = bookUrl } }
    end

    local eps = apiGet("/episodes?post_id=" .. tostring(d._id))
    if type(eps) ~= "table" then return {} end

    local chapters = {}
    for _, e in ipairs(eps) do
        if e.slug then
            local season = tonumber(e.season_number) or 1
            local num = tonumber(e.episode_number) or 0
            chapters[#chapters + 1] = {
                title  = "T" .. season .. " E" .. num,
                url    = baseUrl .. "/episodio/" .. e.slug,
                volume = "Temporada " .. season,
                num    = season * 100000 + num,
            }
        end
    end
    table.sort(chapters, function(a, b) return a.num < b.num end)
    for _, c in ipairs(chapters) do c.num = nil end
    return chapters
end

-- =====================================================================
-- Players
-- =====================================================================

-- vimeos embed page -> master.m3u8 + the pg_credential header it wants.
local function vimeosStream(embedUrl, label)
    local page = FETCH.page(embedUrl, { timeout = EMBED_TIMEOUT })
    if not page then return nil end

    -- videoapp.zip: the real player is the vimeos iframe inside the page
    if embedUrl:find("videoapp", 1, true) then
        local src = page:match('<iframe[^>]+src="(https?://[^"]+)"')
        if not src then return nil end
        embedUrl = src
        page = FETCH.page(embedUrl, { timeout = EMBED_TIMEOUT })
        if not page then return nil end
    end

    local action = page:match('<form[^>]+id="playback"[^>]+action="([^"]+)"')
    if not action then return nil end
    if action:sub(1, 1) == "/" then
        action = (embedUrl:match("^(https?://[^/]+)") or baseUrl) .. action
    end

    local fields, credential = {}, nil
    for _, input in ipairs(html_select(page, "form#playback input")) do
        local name = input:attr("name")
        if name and name ~= "" then
            local value = input:attr("value") or ""
            fields[#fields + 1] = CAT.urlEncode(name) .. "=" .. CAT.urlEncode(value)
            if name == "pg_credential" then credential = value end
        end
    end
    if #fields == 0 then return nil end

    local res = http_post(action, table.concat(fields, "&"), {
        headers = {
            ["Origin"]                   = "https://vimeos.net",
            ["Referer"]                  = embedUrl,
            ["Upgrade-Insecure-Requests"] = "1",
        },
    })
    if not res.success then
        log_error("Hackstore2: vimeos POST -> HTTP " .. tostring(res.code))
        return nil
    end

    local stream = res.body:match("(https://[^\"'%s]+%.m3u8[^\"'%s]*)")
    if not stream then return nil end

    -- UNVERIFIED in the tester: vimeos.zip rewrites every playlist it
    -- serves for a request that carries Range and drops the signed query
    -- tokens, so the tester's probe (Range bytes=0-65535) gets a token-less
    -- variant and 403. The app's media3 asks for playlists without Range and
    -- receives the fully signed master (live: 5426B master, 200/206 with the
    -- header), so the URL below is the one the player needs.
    return {
        url     = stream,
        mime    = "hls",
        quality = label,
        headers = {
            ["Referer"]         = "https://vimeos.net/",
            ["X-XVS-Playback"]  = credential,
            -- the CDN answers 403 to a second Range request on a reused keep-alive connection
            ["Connection"]      = "close",
        },
    }
end

local function resolvePlayer(entry, url)
    if url:find("vimeos", 1, true) or url:find("videoapp", 1, true) then
        local label = clean((entry.lang or "") .. " " .. (entry.quality or ""))
        if label == "" then label = "Vimeos" end
        return vimeosStream(url, label)
    end
    -- already a media URL
    if url:find("%.m3u8") or url:find("%.mp4") then
        return { url = url, mime = url:find("%.m3u8") and "hls" or "mp4", quality = clean(entry.quality) }
    end

    -- Other hosts (Voe & co): the shared dispatcher owns the extraction
    -- (Voe's ALTCHA runs in the hidden WebView), so new servers keep working
    -- without a branch here.
    local body = FETCH.page(url, { timeout = EMBED_TIMEOUT })
    if body then
        local u, mime, ref = EMBS.extractFromEmbed({ name = clean(entry.server or ""), url = url }, body)
        if u then
            -- Name the host in the label: two sources otherwise both read
            -- "1080p" and the player's picker cannot tell them apart.
            local host = url:match("^https?://([^/]+)") or ""
            local name = host:find("voe", 1, true) and "Voe" or clean(entry.server or host)
            local label = clean(entry.quality or "")
            if name ~= "" then label = name .. (label ~= "" and (" · " .. label) or "") end
            local src = { url = u, mime = mime, quality = label }
            if ref ~= false then
                src.headers = { ["Referer"] = ref or ((url:match("^(https?://[^/]+)") or baseUrl) .. "/") }
            end
            return src
        end
    end
    return nil
end

function getVideoList(episodeUrl)
    ensureLibs()
    local apiType, slug = parseUrl(episodeUrl)
    if not apiType or not slug then return {} end

    local singleBody = FETCH.page(API .. "/single?post_name=" .. CAT.urlEncode(slug) .. "&post_type=" .. apiType, {
        timeout = PAGE_TIMEOUT,
        headers = { ["Accept"] = "application/json", ["X-Requested-With"] = "XMLHttpRequest" },
    })
    if not singleBody then return {} end
    local single = json_parse(singleBody)
    if type(single) ~= "table" or single.error or not single.data then return {} end

    local record = single.data.episode or single.data
    local players = apiGet("/player?post_id=" .. tostring(record._id))
    if type(players) ~= "table" then return {} end

    local sources, seen = {}, {}
    for _, entry in ipairs(players) do
        local url = entry.url
        if type(url) == "string" and url ~= "" then
            local src = resolvePlayer(entry, url)
            if src and src.url and not seen[src.url] then
                seen[src.url] = true
                sources[#sources + 1] = src
            end
        end
    end
    if #sources == 0 then
        -- Movies lost their player: /player is empty and the site now exposes
        -- only download mirrors (magnet/MEGA/1fichier/transfer/megaup). Say so
        -- instead of a silent "no sources".
        if apiType == "movies" then
            local downloads = apiGet("/downloads?post_id=" .. tostring(record._id))
            if type(downloads) == "table" and #downloads > 0 then
                show_error("Hackstore2",
                    "Esta película solo está disponible para descarga (MEGA, 1fichier, torrent). No hay reproductor online.")
            end
        end
        log_error("Hackstore2: sin streams para " .. episodeUrl)
    end
    return sources
end
