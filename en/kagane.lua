id       = "kagane"
name     = "Kagane"
-- Version: 1.0.0
version  = "1.0.0"
baseUrl  = "https://kagane.moe"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/kagane.png"
content_type = "manga"
search_filters = true
-- kstatic.to authorizes page-image reads by the source Origin, not Referer.
-- The app adds `Origin` to image requests only for sources declaring this.
image_origin = "https://kagane.moe"

-- Kagane is a Next.js SPA; there is no server-rendered HTML. Everything goes
-- through the public JSON API (verified live on 2026-12-03):
--   POST /api/v2/search/series?page=N&size=30&sort=updated_at,desc&facets=true
--        body: {title, format, publication_status, age_rating, genres{values,match_all},
--               start_year{min,max}, current_books{min,max}, ...}
--   GET  /api/v2/series/<series_id>                    -> book metadata
--   GET  /api/v2/series/<series_id>/books/index?fields=List -> chapter tuples
--   POST /api/integrity                                -> {token} (5 min, header x-integrity-token)
--   POST /api/v2/books/<book_id>                       -> {manifest.pages, cache_url, access_token}
--
-- Reading pages: image URLs point at kstatic.to and are signed with access_token;
-- the CDN also requires `Origin: https://kagane.moe` (the source Origin).
-- `image_origin` above makes app builds that support it send that header on
-- image requests; builds without it send only Referer/User-Agent and get 404.
--
-- UNVERIFIED: in-app chapter rendering. The manifest/token flow is verified
-- (POST /api/integrity + POST /api/v2/books/<id>) and the CDN returns
-- 200 image/jpeg when Origin is sent (404 {"error":-7} without it). The
-- tester's raw image download does not send Origin, so page_list images 404
-- there even though the plugin/API path is correct.

-- Old builds ship no require_lib: keep the plugin loadable (a top-level error
-- would drop it from the source list) and fail visibly on the first call.
local _libs
local function LIB(id)
    if type(require_lib) ~= "function" then
        show_error("Requires NoveLA update", "This plugin needs the shared libraries")
        error("Requires NoveLA update (require_lib)", 0)
    end
    if not _libs then _libs = {} end
    if not _libs[id] then _libs[id] = require_lib(id) end
    return _libs[id]
end

-- All API calls live on kagane.moe behind Cloudflare; the engine's CF
-- interceptor solves the challenge and retries. JSON in, JSON out.
local JSON_HEADERS = {
    ["Accept"] = "application/json",
    ["Content-Type"] = "application/json",
}

local function apiPost(url, body)
    local r = http_post(url, body or "{}", { headers = JSON_HEADERS })
    if not r.success then return nil end
    local ok, data = pcall(json_parse, r.body)
    if not ok or type(data) ~= "table" then return nil end
    return data
end

local function apiGet(url)
    local r = http_get(url, { headers = { ["Accept"] = "application/json" } })
    if not r.success then return nil end
    local ok, data = pcall(json_parse, r.body)
    if not ok or type(data) ~= "table" then return nil end
    return data
end

local function urlEncode(s)
    return LIB("catalog").urlEncode(s)
end

-- Show every result by default: all age ratings, explicit and disturbing
-- content included. The API treats is_pornographic/is_disturbing as filters
-- when present (true = ONLY that kind), so they are omitted entirely — the
-- site's own client deletes these keys in showAdult mode.
local function baseBody()
    return {
        age_rating = { "Safe", "FifteenPlus", "EighteenPlus" },
    }
end

local function seriesItem(s)
    local sid = tostring(s.series_id or "")
    if sid == "" or s.title == nil then return nil end
    local slug = tostring(s.slug or "")
    local url = baseUrl .. "/series/" .. slug .. "-" .. sid
    local cover = ""
    if s.cover_image_id then cover = baseUrl .. "/api/v2/image/" .. tostring(s.cover_image_id) .. "/compressed" end
    local item = { title = string_clean(tostring(s.title)), url = url, cover = cover }
    -- Search cards expose `rating` on a 0..100 scale.
    local r = tonumber(s.rating)
    if r and r > 0 then
        if r > 10 then r = r / 10 end
        item.rating = tostring(math.floor(r * 10 + 0.5) / 10) .. "/10"
    end
    return item
end

local function runSearch(index, body, sort)
    local url = baseUrl .. "/api/v2/search/series?page=" .. tostring(index)
        .. "&size=30&sort=" .. urlEncode(sort or "updated_at,desc") .. "&facets=true"
    local data = apiPost(url, json_stringify(body))
    if not data then return { items = {}, hasNext = false } end
    local items = {}
    local content = data.content
    if type(content) == "table" then
        for _, s in ipairs(content) do
            local item = seriesItem(s)
            if item then table.insert(items, item) end
        end
    end
    local totalPages = tonumber(data.total_pages) or 0
    local hasNext = #items > 0
    if totalPages > 0 then hasNext = (index + 1) < totalPages end
    return { items = items, hasNext = hasNext }
end

function getCatalogList(index)
    return runSearch(index or 0, baseBody(), "updated_at,desc")
end

function getCatalogSearch(index, query)
    local body = baseBody()
    body.title = query
    return runSearch(index or 0, body, "updated_at,desc")
end

-- ── Filters ──────────────────────────────────────────────────────────────────

-- genre_type == "genre"/"theme" from GET /api/v2/genres/list (55 entries).
local FILTER_GENRES = {
    { value = "019c3a02-5288-777a-b5d8-1bf9f79163ae", label = "AI" },
    { value = "019c1fe4-fabf-7242-a0a8-7866f98f705e", label = "Action" },
    { value = "019c1b6f-b682-7fee-9a9b-86e648b77e9e", label = "Adventure" },
    { value = "019c1fe5-51fe-7f26-aee3-f057ac50f81d", label = "Comedy" },
    { value = "019c3a02-b00d-731d-884c-41460acc81e4", label = "Coming of Age" },
    { value = "019c2043-f726-7f78-9c58-7caf4662bf1f", label = "Cooking" },
    { value = "019c2043-d238-744b-8d5a-21bbc5166bd7", label = "Crime" },
    { value = "019c1fe8-cad1-7842-82a7-db5a87fc0a5a", label = "Demons" },
    { value = "019c1b6f-3d3b-7528-a3e2-a791cfdcc4f7", label = "Drama" },
    { value = "019c200d-6238-7364-9422-c50bd75e4e0d", label = "Ecchi" },
    { value = "019c1b6f-51ed-7991-a796-a8ca26e86666", label = "Fantasy" },
    { value = "019c1fe7-5189-7619-9094-6e4b85c139ec", label = "Gender Bender" },
    { value = "019c1fe6-6717-77fa-8205-85d8e8a8755c", label = "Gore" },
    { value = "019c1fe8-74eb-73e6-840e-7916f145012e", label = "Harem" },
    { value = "019c3a01-d241-7d44-836d-095b98d4dc1e", label = "Hentai" },
    { value = "019c1fe6-7ea3-7741-9191-5ba94f6e9552", label = "Historical" },
    { value = "019c1b6f-c2e3-7909-93cf-0a48a2f2278f", label = "Horror" },
    { value = "019c1fe6-3ba5-7e76-aa0d-8756c314e2fa", label = "Isekai" },
    { value = "019c1feb-8388-7c89-8c2d-ddfb530065e6", label = "LGBTQIA+" },
    { value = "019c1fe8-2221-7d69-9cd2-b67d64924994", label = "Magic" },
    { value = "019c1fe7-13fa-7019-a5a6-e7bbceb200f2", label = "Magical Girls" },
    { value = "019c1fe8-4c93-7f12-a6f0-e805fe4ade21", label = "Martial Arts" },
    { value = "019c2044-1fd9-7e84-b9c9-cbf20945a664", label = "Mecha" },
    { value = "019c1fe7-2c1e-730c-af33-ca3bef3a161d", label = "Medical" },
    { value = "019c1fe8-e822-7938-a04c-dee0a24f022c", label = "Military" },
    { value = "019c1fe8-3261-7c3d-9103-428f9a54eb41", label = "Monsters" },
    { value = "019c200f-1825-738c-b7c1-67266b9520b1", label = "Music" },
    { value = "019c1b6f-7991-7edb-8c7f-df6876f09a94", label = "Mystery" },
    { value = "019c1fe8-a048-7453-a06d-212678bf777a", label = "Office Workers" },
    { value = "019c22cd-bb85-7541-9db6-7e6ea3394d0b", label = "Omegaverse" },
    { value = "019c1fe7-380c-72a5-8668-930c5e90ec44", label = "Philosophical" },
    { value = "019c1fe9-4fe3-776a-b11c-a14d76a52e7d", label = "Police" },
    { value = "019c1fe9-0e7c-7782-8265-c29ee6c19e79", label = "Post-Apocalyptic" },
    { value = "019c1ee5-dfa9-7b69-86a8-16831c1d81fe", label = "Psychological" },
    { value = "019c1fe8-5a6d-73bd-835d-16ae059bce6e", label = "Reincarnation" },
    { value = "019c1fe8-8837-78de-a911-f54754c2e713", label = "Reverse Harem" },
    { value = "019beb9a-a36a-718c-b551-d917a0818cc7", label = "Romance" },
    { value = "019c1fe7-db44-77a1-acc2-28c2bbb49ae1", label = "School Life" },
    { value = "019c1fe5-b704-72a6-a676-a8ad87ebcdd8", label = "Sci-Fi" },
    { value = "019c1ee5-626f-7284-b5e8-8f3df5c5f76b", label = "Shoujo Ai" },
    { value = "019c1ee5-4be9-766d-b545-5b87d7cdff96", label = "Shounen Ai" },
    { value = "019c1fe5-84d9-7a67-9240-1f303dc231bc", label = "Slice of Life" },
    { value = "019c2042-2a6f-7bcb-9c29-6098b8426aee", label = "Smut" },
    { value = "019c1fe6-bc40-7aa4-bac6-29a6cc29b559", label = "Sports" },
    { value = "019c1b6f-9c7b-77a0-8b54-e62925422b91", label = "Supernatural" },
    { value = "019c1fe8-b2ab-7e15-a55b-9fb28901cc9d", label = "Survival" },
    { value = "019c1fe6-0228-7052-98a2-fe6df7994d93", label = "Thriller" },
    { value = "019c1fe8-f932-7a19-a502-4ad6a2adfae4", label = "Time Travel" },
    { value = "019c1fe6-211d-7e73-927d-3c54b66a9055", label = "Tragedy" },
    { value = "019c1fe9-78cc-7d2e-be56-cc3f8442ccf0", label = "Vampires" },
    { value = "019c1fe9-21a7-7bbd-9763-10a5855a8e5c", label = "Video Games" },
    { value = "019c1fe9-3609-73d2-b4bf-8420cc15c5b2", label = "Villainess" },
    { value = "019c1fe7-0344-755b-b4df-c019f4cdbc21", label = "Wuxia" },
    { value = "019c1ee5-38f9-7324-9f7d-07a01dbf88a6", label = "Yaoi" },
    { value = "019c1ee5-7e79-7fd2-8fcc-de739858c851", label = "Yuri" },
}

local FILTER_FORMATS = {
    { value = "Manga", label = "Manga" },
    { value = "Manhwa", label = "Manhwa" },
    { value = "Manhua", label = "Manhua" },
    { value = "Comic", label = "Comic" },
    { value = "Other", label = "Other" },
}

local FILTER_STATUS = {
    { value = "Ongoing", label = "Ongoing" },
    { value = "Completed", label = "Completed" },
    { value = "Hiatus", label = "Hiatus" },
    { value = "Abandoned", label = "Abandoned" },
}

local FILTER_SORT = {
    { value = "updated_at,desc", label = "Last Updated" },
    { value = "created_at,desc", label = "Date Added" },
    { value = "avg_views_week,desc", label = "Popular This Week" },
    { value = "rating,desc", label = "Rating" },
    { value = "title,asc", label = "Title A-Z" },
}

function getFilterList()
    return {
        { type = "select", key = "sort", label = "Sort By", defaultValue = "updated_at,desc", options = FILTER_SORT },
        { type = "checkbox", key = "format", label = "Format", options = FILTER_FORMATS },
        { type = "checkbox", key = "status", label = "Status", options = FILTER_STATUS },
        { type = "checkbox", key = "genre", label = "Genres", options = FILTER_GENRES },
        { type = "switch", key = "genres_all", label = "Must match all genres", defaultValue = true },
        { type = "text", key = "year_from", label = "Year from", defaultValue = "" },
        { type = "text", key = "year_to", label = "Year to", defaultValue = "" },
        { type = "text", key = "chapters_min", label = "Min chapters", defaultValue = "" },
        { type = "text", key = "chapters_max", label = "Max chapters", defaultValue = "" },
    }
end

local function toInt(v)
    if type(v) == "number" then return math.floor(v) end
    if type(v) == "string" then return tonumber(string_trim(v)) end
    return nil
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local q = filters._query
    if type(q) == "table" then q = q[1] end

    local body = baseBody()
    if q and q ~= "" then body.title = q end

    local formats = filters["format_included"] or {}
    if #formats > 0 then body.format = formats end

    local statuses = filters["status_included"] or {}
    if #statuses > 0 then body.publication_status = statuses end

    local genres = filters["genre_included"] or {}
    if #genres > 0 then
        body.genres = { values = genres, match_all = (filters["genres_all"] ~= "false") }
    end

    local yf, yt = toInt(filters["year_from"]), toInt(filters["year_to"])
    if yf or yt then body.start_year = { min = yf, max = yt } end

    local cm, cx = toInt(filters["chapters_min"]), toInt(filters["chapters_max"])
    if cm or cx then body.current_books = { min = cm, max = cx } end

    local sort = filters["sort"]
    if sort == nil or sort == "" then sort = "updated_at,desc" end
    return runSearch(index or 0, body, sort)
end

-- ── Book metadata ───────────────────────────────────────────────────────────

-- Series URLs look like https://kagane.moe/series/<slug>-<uuid>; the UUID is
-- the last 36 chars of the path segment.
local function seriesId(url)
    local seg = string.match(url or "", "/series/([^/?#]+)")
    if not seg then return nil end
    if #seg < 36 then return nil end
    return string.sub(seg, -36)
end

local _bookCache = {}
local function seriesJson(bookUrl)
    local id = seriesId(bookUrl)
    if not id then return nil end
    if _bookCache[bookUrl] then return _bookCache[bookUrl] end
    local data = apiGet(baseUrl .. "/api/v2/series/" .. id)
    if data then _bookCache[bookUrl] = data end
    return data
end

function getBookTitle(bookUrl)
    local d = seriesJson(bookUrl)
    if d and d.title then return string_clean(tostring(d.title)) end
    return nil
end

function getBookCoverImageUrl(bookUrl)
    local d = seriesJson(bookUrl)
    if not d then return nil end
    -- /api/v2/image/<id>/compressed takes an IMAGE id. main_cover_id is a
    -- COVER id, so resolve it against series_covers[].cover_id -> image_id.
    local main = d.main_cover_id
    local id = nil
    if type(d.series_covers) == "table" then
        for _, c in ipairs(d.series_covers) do
            if c.image_id and (c.cover_id == main or c.is_main) then id = c.image_id break end
        end
        if not id and d.series_covers[1] then id = d.series_covers[1].image_id end
    end
    if not id then return nil end
    return baseUrl .. "/api/v2/image/" .. tostring(id) .. "/compressed"
end

function getBookDescription(bookUrl)
    local d = seriesJson(bookUrl)
    if d and d.description and d.description ~= "" then
        return string_trim(tostring(d.description))
    end
    return nil
end

function getBookGenres(bookUrl)
    local d = seriesJson(bookUrl)
    local out = {}
    if d and type(d.genres) == "table" then
        for _, g in ipairs(d.genres) do
            if g.genre_name and g.genre_name ~= "" then table.insert(out, tostring(g.genre_name)) end
        end
    end
    return out
end

function getBookStatus(bookUrl)
    local d = seriesJson(bookUrl)
    if d and d.publication_status then return tostring(d.publication_status) end
    return nil
end

-- average_rating/bayesian_rating are 0..100; the app wants an explicit 0..10
-- scale, so divide by 10 when needed and keep one decimal.
function getBookRating(bookUrl)
    local d = seriesJson(bookUrl)
    if not d then return nil end
    local n = tonumber(d.average_rating)
    if not n or n <= 0 then n = tonumber(d.bayesian_rating) end
    if not n or n <= 0 then return nil end
    if n > 10 then n = n / 10 end
    return tostring(math.floor(n * 10 + 0.5) / 10) .. "/10"
end

function getBookLastUpdate(bookUrl)
    local d = seriesJson(bookUrl)
    if d and d.updated_at then return LIB("meta").normalizeDate(tostring(d.updated_at)) end
    return nil
end

function getBookAuthor(bookUrl)
    local d = seriesJson(bookUrl)
    if not d or type(d.series_staff) ~= "table" then return nil end
    local names = {}
    for _, s in ipairs(d.series_staff) do
        if s.name and s.name ~= "" and (s.role == "Author" or s.role == nil) then
            table.insert(names, tostring(s.name))
        end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

-- ── Chapter list ────────────────────────────────────────────────────────────

-- books/index tuple fields:
-- ["book_id","sort_no","chapter_no","volume_no","group_ix","released_at",
--  "title","page_count","published_on","internal_release"]
function getChapterList(bookUrl)
    local id = seriesId(bookUrl)
    if not id then return {} end
    local data = apiGet(baseUrl .. "/api/v2/series/" .. id .. "/books/index?fields=List")
    if not data or type(data.books) ~= "table" then return {} end
    local chapters = {}
    local seen = {}
    for _, b in ipairs(data.books) do
        local bookId = b[1]
        if bookId then
            local url = bookUrl .. "/reader/" .. tostring(bookId)
            if not seen[url] then
                seen[url] = true
                local title = b[7]
                if not title or title == "" then
                    local ch = b[3]
                    title = ch and ("Chapter " .. tostring(ch)) or "Chapter"
                end
                local entry = { title = string_clean(tostring(title)), url = url }
                local released = tonumber(b[6])
                if released and released > 0 then entry.uploaded = released end
                table.insert(chapters, entry)
            end
        end
    end
    -- The books endpoint returns sort_no ascending; keep that order.
    return chapters
end

-- ── Chapter pages ───────────────────────────────────────────────────────────

local function lastUuid(url)
    local s = tostring(url or "")
    s = string.gsub(s, "[?#].*$", "")
    s = string.gsub(s, "/+$", "")
    local tail = string.match(s, "([%w%-]+)$")
    if tail and #tail >= 36 then return string.sub(tail, -36) end
    return nil
end

-- Pages need a short-lived integrity token plus the per-book manifest.
-- Verified: POST /api/integrity -> {token}; POST /api/v2/books/<id> with
-- x-integrity-token -> {manifest.pages, cache_url, access_token}.
local function bookManifest(bookId)
    local t = apiPost(baseUrl .. "/api/integrity", "{}")
    if not t or not t.token then
        log_error("kagane: integrity token failed")
        return nil
    end
    local headers = {
        ["Accept"] = "application/json",
        ["Content-Type"] = "application/json",
        ["x-integrity-token"] = tostring(t.token),
    }
    local r = http_post(baseUrl .. "/api/v2/books/" .. bookId, "{}", { headers = headers })
    if not r.success then
        log_error("kagane: book manifest failed code=" .. tostring(r.code))
        return nil
    end
    local ok, data = pcall(json_parse, r.body)
    if not ok or type(data) ~= "table" then return nil end
    return data
end

function getPageList(html, url)
    local bookId = lastUuid(url)
    if not bookId then
        log_error("kagane: no book id in " .. tostring(url))
        return {}
    end
    local d = bookManifest(bookId)
    if not d or type(d.manifest) ~= "table" or type(d.manifest.pages) ~= "table" then
        return {}
    end
    local cacheUrl = tostring(d.cache_url or "https://kstatic.to")
    local token = tostring(d.access_token or "")
    -- `page` returns a JPEG transcode of the stored JXL; more decoders handle
    -- JPEG than JXL. `page/original` serves image/jxl.
    local pages = {}
    local seen = {}
    for _, p in ipairs(d.manifest.pages) do
        local pid = p.page_id
        if pid then
            local ext = tostring(p.ext or "jxl")
            local img = cacheUrl .. "/api/v2/books/page/" .. bookId .. "/" .. tostring(pid)
                .. "." .. ext .. "?token=" .. token
            if not seen[img] then
                seen[img] = true
                table.insert(pages, img)
            end
        end
    end
    if #pages == 0 then log_error("kagane: empty manifest for " .. bookId) end
    return pages
end

function getChapterText(html, url)
    local out = {}
    for _, src in ipairs(getPageList(html, url)) do
        table.insert(out, '<img src="' .. src:gsub("&", "&amp;") .. '">')
    end
    return table.concat(out, "\n")
end
