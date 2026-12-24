-- =====================================================================
-- Plugin: EntrePeliculasySeries (content_type = "video")
-- Base URL: https://entrepeliculasyseries.nz
--
-- Server-rendered catalogue (/peliculas, /series, /animes, ?page=N).
-- Player is embed69:
--   * movie page -> iframe/player-tab /vidurl/<tmdb-id>/
--   * series/anime -> /api/episodio/<type>/<slug>/<season>/<episode>
--                     returns html with data-url="/vidurl/<id>-<s>x<e>/"
--   * the /vidurl/ page ships `dataLink` as an AES-CBC ciphertext list; the
--     key is sha256(LINK_CHALLENGE .. LINK_SALT) from the same page
--     (verified live 2026-12-06: decrypted to voe.sx / morencius.com /
--     hglink.to embeds; morencius unpacks to a master.m3u8).
-- Episode anchors on the series page are same-page hashes (#s1-e2), so the
-- episode URL keeps the hash and getVideoList reads season/episode from it.
-- =====================================================================

id           = "entrepeliculasyseries"
name         = "EntrePeliculasySeries"
version      = "1.0.2"
baseUrl      = "https://entrepeliculasyseries.nz"
language     = "es"
content_type = "video"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/entrepeliculasyseries.png"
search_filters = true

local PAGE_TIMEOUT  = 15000
local EMBED_TIMEOUT = 20000

-- catalogue path -> detail path (singular) and api type
local DETAIL = {
    peliculas = "pelicula",
    series    = "serie",
    animes    = "anime",
}
local API_TYPE = { pelicula = "pelicula", serie = "serie", anime = "anime" }

local GENRE_LIST = {
    { "accion", "Acción" }, { "animacion", "Animación" }, { "aventura", "Aventura" },
    { "belica", "Bélica" }, { "ciencia-ficcion", "Ciencia Ficción" }, { "comedia", "Comedia" },
    { "crimen", "Crimen" }, { "documental", "Documental" }, { "drama", "Drama" },
    { "fantasia", "Fantasía" }, { "familia", "Familia" }, { "guerra", "Guerra" },
    { "historia", "Historia" }, { "romance", "Romance" }, { "suspense", "Suspense" },
    { "terror", "Terror" }, { "western", "Western" }, { "misterio", "Misterio" },
}
local GENRE_SET = {}
for _, g in ipairs(GENRE_LIST) do GENRE_SET[g[1]] = true end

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
    if rawget(_G, "aes_decrypt") == nil or rawget(_G, "sha256") == nil or rawget(_G, "base64_decode_bytes") == nil then
        show_error("Se requiere actualizar NoveLA", "Este complemento necesita funciones nuevas (aes_decrypt, sha256). Actualice la aplicación.")
        error("Se requiere una versión más reciente de la aplicación", 0)
    end
end

local function clean(s)
    if not s then return "" end
    return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function absUrl(href) return URLS.absUrl(baseUrl, href) end

-- =====================================================================
-- Catalogue
-- =====================================================================

local function parseCards(body)
    local items = {}
    for _, card in ipairs(html_select(body, "article.post")) do
        local a = html_select_first(card.html, "a[href]")
        local href = a and (a.href ~= "" and a.href or a:attr("href"))
        if href and href:find("/%w+/") then
            local h2 = html_select_first(card.html, "h2.title") or html_select_first(card.html, "h2")
            local title = h2 and clean(h2.text) or clean(a:attr("title"))
            if title ~= "" then
                local img = html_select_first(card.html, "img")
                items[#items + 1] = {
                    title = title,
                    url   = absUrl(href),
                    cover = img and absUrl(img:attr("src") or img:attr("data-src") or "") or nil,
                }
            end
        end
    end
    return items
end

local function cataloguePage(section, page)
    local body = FETCH.page(baseUrl .. "/" .. section .. "?page=" .. page, { timeout = PAGE_TIMEOUT })
    if not body then return {}, false end
    local items = parseCards(body)
    local hasNext = #items > 0 and body:find("?page=" .. (page + 1), 1, true) ~= nil
    return items, hasNext
end

local function searchPage(query, page)
    local url = baseUrl .. "/search?s=" .. CAT.urlEncode(query)
    if page > 1 then url = url .. "&page=" .. page end
    local body = FETCH.page(url, { timeout = PAGE_TIMEOUT })
    if not body then return {}, false end
    local items = parseCards(body)
    return items, #items > 0 and body:find("?page=" .. (page + 1), 1, true) ~= nil
end

function getCatalogList(index)
    ensureLibs()
    local items, hasNext = cataloguePage("peliculas", CAT.nextIndex(index))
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
    return {
        { type = "select", key = "section", label = "Sección", defaultValue = "peliculas",
          options = {
              { value = "peliculas", label = "Películas" },
              { value = "series",    label = "Series" },
              { value = "animes",    label = "Animes" },
          } },
        { type = "select", key = "genre", label = "Género", defaultValue = "", options = genreOptions },
        { type = "select", key = "sort", label = "Orden", defaultValue = "recientes",
          options = {
              { value = "recientes", label = "Recientes" },
              { value = "populares", label = "Populares" },
          } },
    }
end

function getCatalogFiltered(index, filters)
    ensureLibs()
    if type(filters) ~= "table" then filters = {} end
    local section = filters["section"] or "peliculas"
    if not DETAIL[section] then section = "peliculas" end

    local q = filters["_query"]
    if type(q) == "table" then q = q[1] end

    local genre = filters["genre"] or ""
    if not GENRE_SET[genre] then genre = "" end
    local sort = filters["sort"] or "recientes"
    if sort ~= "populares" then sort = "recientes" end

    local page = CAT.nextIndex(index)
    local items, hasNext
    if type(q) == "string" and q ~= "" then
        items, hasNext = searchPage(q, page)
    elseif genre ~= "" then
        -- genre pages only exist for movies and have no popular variant
        items, hasNext = cataloguePage("generos/" .. genre, page)
    elseif sort == "populares" then
        items, hasNext = cataloguePage(section .. "/populares", page)
    else
        items, hasNext = cataloguePage(section, page)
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
    local el = html_select_first(body, "h1.movie-title") or html_select_first(body, "h1")
    return el and clean(el.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return nil end
    local cover = html_attr(body, ".movie-poster img", "src")
    if cover == "" then cover = html_attr(body, 'meta[property="og:image"]', "content") end
    return cover ~= "" and absUrl(cover) or nil
end

function getBookDescription(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return nil end
    local el = html_select_first(body, "h2.movie-description")
    return el and clean(el.text) or nil
end

function getBookGenres(bookUrl)
    ensureLibs()
    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return {} end
    local out, seen = {}, {}
    for _, a in ipairs(html_select(body, ".movie-genres a")) do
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

local function isMovie(bookUrl)
    return bookUrl:find("/pelicula/", 1, true) ~= nil
end

function getChapterList(bookUrl)
    ensureLibs()
    if isMovie(bookUrl) then
        return { { title = "Película", url = bookUrl } }
    end

    local body = FETCH.page(bookUrl, { timeout = PAGE_TIMEOUT })
    if not body then return {} end

    local chapters, seen = {}, {}
    for _, a in ipairs(html_select(body, "a[data-episode-link], a[data-episode]")) do
        local season = tonumber(a:attr("data-season"))
        local episode = tonumber(a:attr("data-episode"))
        if season and episode then
            local key = season .. "-" .. episode
            if not seen[key] then
                seen[key] = true
                local href = a.href
                if not href or href == "" then href = a:attr("href") end
                local chapterUrl = absUrl(href)
                if not chapterUrl:find("#s" .. season .. "%-e" .. episode) then
                    chapterUrl = chapterUrl .. "#s" .. season .. "-e" .. episode
                end
                chapters[#chapters + 1] = {
                    title  = "Temporada " .. season .. " Episodio " .. episode,
                    url    = chapterUrl,
                    volume = "Temporada " .. season,
                    s = season, e = episode,
                }
            end
        end
    end
    table.sort(chapters, function(x, y)
        if x.s ~= y.s then return x.s < y.s end
        return x.e < y.e
    end)
    for _, c in ipairs(chapters) do c.s, c.e = nil, nil end
    return chapters
end

-- =====================================================================
-- Player (embed69)
-- =====================================================================

local function playerPageFor(url)
    -- movie: the page itself carries the /vidurl/ frame;
    -- episode: the page hash is resolved through the JSON API.
    local kind, slug = url:match("^https?://[^/]+/([%w-]+)/([^/?#]+)")
    if not kind then return nil end

    if kind == "pelicula" then
        local body = FETCH.page(url, { timeout = PAGE_TIMEOUT })
        if not body then return nil end
        return body
    end

    local season, episode = url:match("#s(%d+)%-e(%d+)")
    if not season then return nil end
    local apiType = API_TYPE[kind] or "serie"
    local api = baseUrl .. "/api/episodio/" .. apiType .. "/" .. slug .. "/" .. season .. "/" .. episode
    local body = FETCH.page(api, {
        timeout = PAGE_TIMEOUT,
        headers = { ["Accept"] = "application/json" },
    })
    if not body then return nil end
    local data = json_parse(body)
    return type(data) == "table" and data.html or nil
end

local function vidUrlFrom(html)
    local u = html:match('data%-url="([^"]*vidurl[^"]*)"')
    if not u then u = html:match('<iframe[^>]+src="([^"]*vidurl[^"]*)"') end
    return u and absUrl(u) or nil
end

-- /vidurl/ page -> list of decrypted embed URLs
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
                    local iv = raw:sub(1, 16)
                    local plain = aes_decrypt(link, key, iv)
                    -- aes_decrypt decrypts the whole base64 blob, so the
                    -- leading IV block comes back as 16 bytes of garbage;
                    -- the URL after it is intact (live-verified).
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

-- Some CDN edges answer the unsigned master (relative variant URIs without
-- the signed query) to non-browser clients. The query belongs to the whole
-- playlist path, so rebuild the variant URL with it and hand the player the
-- media playlist directly.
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

function getVideoList(episodeUrl)
    ensureLibs()
    local page = playerPageFor(episodeUrl)
    if not page then return {} end

    local vidurl = vidUrlFrom(page)
    if not vidurl then
        log_error("EntrePeliculasySeries: sin /vidurl/ en " .. episodeUrl)
        return {}
    end

    local embedPage = FETCH.page(vidurl, { timeout = EMBED_TIMEOUT, headers = { ["Referer"] = episodeUrl, ["Sec-Fetch-Dest"] = "iframe" } })
    if not embedPage then return {} end

    local embeds = decryptLinks(embedPage)
    if #embeds == 0 then
        log_error("EntrePeliculasySeries: dataLink vacío en " .. vidurl)
        return {}
    end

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
                local label = clean(emb.name)
                if emb.lang ~= "" then label = label .. " (" .. emb.lang .. ")" end
                -- ref == false: hoster needs no Referer (voe answers 400 to any).
                local headers = {}
                if ref ~= false then
                    headers["Referer"] = ref or URLS.origin(emb.url) or baseUrl .. "/"
                end
                if type(u) == "string" and u:find("%.m3u8") then
                    u = concreteVariant(u, headers)
                    mime = "hls"
                end
                sources[#sources + 1] = {
                    url     = u,
                    mime    = mime,
                    quality = label ~= "" and label or URLS.hostOf(emb.url),
                    headers = headers,
                }
                log_info("EntrePeliculasySeries: OK " .. label .. " (" .. tostring(mime) .. ")")
            elseif not ok then
                log_error("EntrePeliculasySeries: extractor " .. emb.name .. ": " .. tostring(u))
            end
        end
    end
    return sources
end
