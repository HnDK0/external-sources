id       = "atsu"
name     = "Atsumaru"
version  = "1.0.0"
baseUrl  = "https://atsu.moe"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/atsu.png"
content_type = "manga"
search_filters = true

-- Atsumaru is a client-rendered SPA with a JSON API. Every function below
-- works off the API, not the HTML shell: /manga/<id> and /read/<id>/<chapterId>
-- pages contain no chapter data.
--
-- API surface verified live (2026-12-03):
--   GET /api/home2/recentlyUpdated?offset&limit&mediums=Comic   -> {items:[...]}  (mode-based: safe OR adult)
--   GET /api/search/manga?q&query_by&per_page&page&filter_by&sort_by -> {hits:[{document}]}
--   GET /api/manga/page?id=<id>                                 -> {mangaPage:{...}}
--   GET /api/manga/allChapters?mangaId=<id>                     -> {chapters:[...]} newest first
--   GET /api/read/chapter?mangaId&chapterId                     -> {readChapter:{pages:[{image,...}]}}
--   GET /api/explore/availableFilters                           -> {genres:[],tags:[],types:[],statuses:[]}

-- Old builds ship no require_lib: keep the plugin loadable (a top-level error
-- would drop it from the source list) and fail on the first call instead.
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

-- Images live on the CDN, not on the site: atsu.moe/static/* redirects for
-- posters but returns 410 for page images, and /static/pages/... only exists
-- on cdn.atsu.moe (verified with curl). API paths are either "posters/x.jpg"
-- or "/static/posters/x.jpg" — normalise both to the CDN.
local MEDIA = "https://cdn.atsu.moe"

local LIMIT = 40

local function mediaUrl(path)
    if type(path) ~= "string" or path == "" then return nil end
    if path:find("^https?://") then return path end
    if path:sub(1, 1) ~= "/" then path = "/" .. path end
    if not path:find("^/static/") then path = "/static" .. path end
    return MEDIA .. path
end

-- Session-cached GET + JSON parse (the engine calls getBook* in parallel).
local function apiJson(url, timeout)
    local body = LIB("fetch").page(url, { timeout = timeout })
    if not body then return nil end
    local ok, data = pcall(json_parse, body)
    if not ok or type(data) ~= "table" then
        log_error("atsu: json_parse failed for " .. url)
        return nil
    end
    return data
end

-- The site groups chapters from many scanlation groups. Listing every group
-- duplicates each chapter, so keep the group with the most uploads (the site
-- shows one merged list; this is the dominant one).
local function pickMainGroup(list)
    local counts, best, bestN = {}, nil, 0
    for _, ch in ipairs(list) do
        local g = ch.scanlationMangaId or ""
        counts[g] = (counts[g] or 0) + 1
        if counts[g] > bestN then
            bestN = counts[g]
            best = g
        end
    end
    return best
end

local function pathSegs(url)
    local path = url:match("^https?://[^/]+(/.*)$") or url
    local segs = {}
    for s in path:gmatch("[^/?#]+") do segs[#segs + 1] = s end
    return segs
end

local function mangaIdFromUrl(bookUrl)
    if type(bookUrl) ~= "string" then return nil end
    local segs = pathSegs(bookUrl)
    for i = 1, #segs - 1 do
        if segs[i] == "manga" or segs[i] == "read" then return segs[i + 1] end
    end
    return segs[#segs]
end

local function chapterIdsFromUrl(url)
    local segs = pathSegs(url)
    for i = 1, #segs - 2 do
        if segs[i] == "read" then return segs[i + 1], segs[i + 2] end
    end
    return nil, nil
end

local function detail(bookUrl)
    local id = mangaIdFromUrl(bookUrl)
    if not id then return nil end
    local data = apiJson(baseUrl .. "/api/manga/page?id=" .. url_encode(id), 25000)
    return data and data.mangaPage or nil
end

-- mbRating / avgRating are 0..10. The app rejects bare values > 5, so always
-- emit the explicit scale ("9.3/10").
local function formatRating(value)
    local n = tonumber(value)
    if not n or n <= 0 then return nil end
    local r = math.floor(n * 10 + 0.5) / 10
    return tostring(r) .. "/10"
end

local function posterUrl(d)
    local p = d.poster
    if type(p) == "table" then p = p.mediumImage or p.image end
    if type(p) ~= "string" or p == "" then
        p = d.mediumImage or d.posterMedium or d.image or d.posterSmall
    end
    return mediaUrl(p)
end

local function catalogItem(d)
    if type(d) ~= "table" or not d.id then return nil end
    local title = d.title or d.englishTitle
    if type(title) ~= "string" or title == "" then return nil end
    local item = {
        title = string_clean(title),
        url   = baseUrl .. "/manga/" .. d.id,
        cover = posterUrl(d) or "",
    }
    local rating = formatRating(d.mbRating)
    if rating then item.rating = rating end
    return item
end

-- ── Catalog ──

-- Typesense filter used by search + filtered catalog. The site itself sends
-- `medium:=`Comic`` for comics; adult items are NOT filtered out on purpose —
-- the catalogue shows every result. The document type for manhwa is spelled
-- both ways in the data.
local SORTS = {
    popularity    = "views:desc",
    trending      = "trending:desc",
    topRated      = "mbRating:desc",
    recentlyAdded = "dateAdded:desc",
    releaseDate   = "releaseDate:desc",
    title         = "title:asc",
}

local QUERY_BY = "title,englishTitle,otherNames,authors,acronyms"

local function quoteList(values)
    local out = {}
    for _, v in ipairs(values) do out[#out + 1] = "`" .. tostring(v) .. "`" end
    return "[" .. table.concat(out, ",") .. "]"
end

local function searchUrl(index, query, filterParts, sortKey)
    local parts = { "medium:=`Comic`", "hidden:!=true" }
    for _, part in ipairs(filterParts) do parts[#parts + 1] = part end
    local url = baseUrl .. "/api/search/manga"
        .. "?q=" .. url_encode(query)
        .. "&query_by=" .. url_encode(QUERY_BY)
        .. "&per_page=" .. LIMIT
        .. "&page=" .. (index + 1)
        .. "&filter_by=" .. url_encode(table.concat(parts, " && "))
    local sortBy = SORTS[sortKey]
    if sortBy then url = url .. "&sort_by=" .. url_encode(sortBy) end
    return url
end

local function searchItems(data)
    local items = {}
    if not data or type(data.hits) ~= "table" then return items end
    for _, hit in ipairs(data.hits) do
        local item = catalogItem(hit.document)
        if item then table.insert(items, item) end
    end
    return items
end

function getCatalogList(index)
    -- The home2/recentlyUpdated feed is mode-based (safe OR adult, never both),
    -- so the main catalogue uses the search endpoint with q=* and no isAdult
    -- filter: it returns safe and adult together. Typesense has no sortable
    -- update-time field, so the mixed feed is ordered by dateAdded.
    local items = searchItems(apiJson(searchUrl(index, "*", {}, "recentlyAdded"), 20000))
    return { items = items, hasNext = #items >= LIMIT }
end

function getCatalogSearch(index, query)
    if type(query) ~= "string" or string_trim(query) == "" then
        return { items = {}, hasNext = false }
    end
    local items = searchItems(apiJson(searchUrl(index, query, {}, nil), 20000))
    return { items = items, hasNext = #items >= LIMIT }
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local q = filters._query
    if type(q) == "table" then q = q[1] end
    q = string_trim(tostring(q or ""))
    if q == "" then q = "*" end

    local filterParts = {}

    for _, id in ipairs(filters.genres_included or {}) do
        filterParts[#filterParts + 1] = "genreIds:=`" .. tostring(id) .. "`"
    end
    for _, id in ipairs(filters.tags_included or {}) do
        filterParts[#filterParts + 1] = "tagIds:=`" .. tostring(id) .. "`"
    end

    local types = {}
    for _, t in ipairs(filters.types_included or {}) do
        types[#types + 1] = t
        -- the dataset stores most manhwa as "Manwha"
        if t == "Manhwa" then types[#types + 1] = "Manwha" end
    end
    if #types > 0 then
        filterParts[#filterParts + 1] = "type:=" .. quoteList(types)
    end

    local statuses = filters.status_included or {}
    if #statuses > 0 then
        filterParts[#filterParts + 1] = "status:=" .. quoteList(statuses)
    end

    local minChapters = tonumber(filters.min_chapters)
    if minChapters and minChapters > 0 then
        filterParts[#filterParts + 1] = "chapterCount:>=" .. math.floor(minChapters)
    end

    local from, to = tonumber(filters.year_from), tonumber(filters.year_to)
    if from or to then
        local lo = math.floor(from or to)
        local hi = math.floor(to or from)
        if hi < lo then lo, hi = hi, lo end
        local years = {}
        -- releaseYear:=[...] is the form the site itself uses (no range op)
        for y = lo, math.min(hi, lo + 60) do years[#years + 1] = y end
        if #years > 0 then
            filterParts[#filterParts + 1] = "releaseYear:=[" .. table.concat(years, ",") .. "]"
        end
    end

    local items = searchItems(apiJson(searchUrl(index, q, filterParts, filters.sort), 20000))
    return { items = items, hasNext = #items >= LIMIT }
end

function getFilterList()
    -- Genres/types/statuses verified from /api/explore/availableFilters.
    local list = {
        {
            type = "select",
            key = "sort",
            label = "Sort By",
            defaultValue = "popularity",
            options = {
                { value = "popularity",    label = "Most Popular" },
                { value = "trending",      label = "Trending" },
                { value = "topRated",      label = "Top Rated" },
                { value = "recentlyAdded", label = "Recently Added" },
                { value = "releaseDate",   label = "Release Date" },
                { value = "title",         label = "Title A-Z" },
            },
        },
        {
            type = "checkbox",
            key = "types",
            label = "Type",
            options = {
                { value = "Manga",   label = "Manga" },
                { value = "Manhwa",  label = "Manhwa" },
                { value = "Manhua",  label = "Manhua" },
                { value = "OEL",     label = "OEL" },
                { value = "Other",   label = "Other" },
            },
        },
        {
            type = "checkbox",
            key = "status",
            label = "Status",
            options = {
                { value = "Ongoing",   label = "Ongoing" },
                { value = "Completed", label = "Completed" },
                { value = "Hiatus",    label = "Hiatus" },
                { value = "Canceled",  label = "Canceled" },
            },
        },
        {
            type = "checkbox",
            key = "genres",
            label = "Genres",
            options = {
                { value = "39",  label = "Action" },
                { value = "46",  label = "Adult" },
                { value = "37",  label = "Adventure" },
                { value = "180", label = "Boys Love" },
                { value = "6",   label = "Comedy" },
                { value = "31",  label = "Drama" },
                { value = "36",  label = "Fantasy" },
                { value = "4",   label = "Girls Love" },
                { value = "10",  label = "Hentai" },
                { value = "45",  label = "Historical" },
                { value = "44",  label = "Horror" },
                { value = "29",  label = "Martial Arts" },
                { value = "32",  label = "Mystery" },
                { value = "18",  label = "Psychological" },
                { value = "9",   label = "Romance" },
                { value = "1",   label = "Sci-Fi" },
                { value = "7",   label = "Slice of Life" },
                { value = "41",  label = "Smut" },
                { value = "22",  label = "Supernatural" },
                { value = "19",  label = "Thriller" },
                { value = "5",   label = "Tragedy" },
            },
        },
        { type = "text", key = "year_from",    label = "Year from",    defaultValue = "" },
        { type = "text", key = "year_to",      label = "Year to",      defaultValue = "" },
        { type = "text", key = "min_chapters", label = "Min chapters", defaultValue = "" },
    }

    -- 6222 tags exist; only the most used ones are offered as chips.
    local data = apiJson(baseUrl .. "/api/explore/availableFilters", 20000)
    local tags = data and data.tags
    if type(tags) == "table" then
        table.sort(tags, function(a, b)
            return (tonumber(a.safeCount) or 0) > (tonumber(b.safeCount) or 0)
        end)
        local options = {}
        for i = 1, math.min(#tags, 150) do
            options[#options + 1] = { value = tags[i].id, label = tags[i].name }
        end
        table.insert(list, 4, {
            type = "tag_input",
            key = "tags",
            label = "Tags",
            allowCustom = false,
            options = options,
        })
    end
    return list
end

-- ── Book metadata ──

function getBookTitle(bookUrl)
    local d = detail(bookUrl)
    if not d or type(d.title) ~= "string" then return nil end
    local title = string_clean(d.title)
    return title ~= "" and title or nil
end

function getBookCoverImageUrl(bookUrl)
    local d = detail(bookUrl)
    return d and posterUrl(d) or nil
end

function getBookDescription(bookUrl)
    local d = detail(bookUrl)
    if not d or type(d.synopsis) ~= "string" then return nil end
    local text = string_trim(d.synopsis)
    return text ~= "" and text or nil
end

function getBookGenres(bookUrl)
    local d = detail(bookUrl)
    local out = {}
    if not d or type(d.genres) ~= "table" then return out end
    for _, g in ipairs(d.genres) do
        local name = type(g) == "table" and g.name or g
        if type(name) == "string" and name ~= "" then
            table.insert(out, string_clean(name))
        end
    end
    return out
end

function getBookStatus(bookUrl)
    local d = detail(bookUrl)
    if not d or type(d.status) ~= "string" then return nil end
    return string_clean(d.status)
end

function getBookRating(bookUrl)
    local d = detail(bookUrl)
    return d and formatRating(d.avgRating) or nil
end

function getBookAuthor(bookUrl)
    local d = detail(bookUrl)
    if not d or type(d.authors) ~= "table" then return nil end
    local names, seen = {}, {}
    for _, a in ipairs(d.authors) do
        local name = type(a) == "table" and a.name or a
        if type(name) == "string" and name ~= "" and not seen[name] then
            seen[name] = true
            names[#names + 1] = string_clean(name)
        end
    end
    return #names > 0 and table.concat(names, ", ") or nil
end

-- updatedAt is not exposed per book; the newest chapter's createdAt (epoch ms)
-- is the real "last update".
function getBookLastUpdate(bookUrl)
    local d = detail(bookUrl)
    if not d or type(d.chapters) ~= "table" then return nil end
    local newest = 0
    for _, ch in ipairs(d.chapters) do
        local ts = tonumber(ch.createdAt)
        if ts and ts > newest then newest = ts end
    end
    if newest <= 0 then return nil end
    local ok, date = pcall(os.date, "!%Y-%m-%d", math.floor(newest / 1000))
    if ok and date then return date end
    return nil
end

-- ── Chapters ──

function getChapterList(bookUrl)
    local id = mangaIdFromUrl(bookUrl)
    if not id then return {} end

    local data = apiJson(baseUrl .. "/api/manga/allChapters?mangaId=" .. url_encode(id), 30000)
    local list = data and data.chapters
    if type(list) ~= "table" or #list == 0 then
        local d = detail(bookUrl)
        list = d and d.chapters
        if type(list) ~= "table" then return {} end
    end

    -- Several scanlation groups upload the same chapter number. Keep one row
    -- per number, preferring the dominant group (the site shows one merged
    -- list too); fractional chapters from other groups are kept.
    local mainGroup = pickMainGroup(list)
    local byNumber, picked = {}, {}
    for _, ch in ipairs(list) do
        if ch.id then
            local key = ch.number ~= nil and tostring(ch.number) or ("id:" .. ch.id)
            local cur = byNumber[key]
            if cur == nil then
                byNumber[key] = { group = ch.scanlationMangaId or "", ch = ch }
                picked[#picked + 1] = byNumber[key]
            elseif cur.group ~= mainGroup and (ch.scanlationMangaId or "") == mainGroup then
                cur.group = mainGroup
                cur.ch = ch
            end
        end
    end

    -- allChapters is newest-first; the app wants oldest -> newest. Sort by the
    -- chapter number — `index` restarts per scanlation group, so mixing groups
    -- by index would interleave them wrongly. createdAt is upload time, not
    -- chapter order (re-uploads of old chapters would jump to the end).
    table.sort(picked, function(a, b)
        local na, nb = tonumber(a.ch.number), tonumber(b.ch.number)
        if na and nb and na ~= nb then return na < nb end
        return (tonumber(a.ch.index) or 0) < (tonumber(b.ch.index) or 0)
    end)

    local chapters = {}
    for _, p in ipairs(picked) do
        local ch = p.ch
        local title = string_clean(ch.title or "")
        if title == "" then title = "Chapter " .. tostring(ch.number or "") end
        local entry = {
            title = title,
            url   = baseUrl .. "/read/" .. id .. "/" .. ch.id,
        }
        local ts = tonumber(ch.createdAt)
        if ts and ts > 0 then entry.uploaded = math.floor(ts / 1000) end
        table.insert(chapters, entry)
    end
    return chapters
end

function getPageList(html, url)
    local mangaId, chapterId = chapterIdsFromUrl(url)
    if not mangaId or not chapterId then
        log_error("atsu: cannot read ids from chapter url " .. tostring(url))
        return {}
    end
    local data = apiJson(baseUrl .. "/api/read/chapter?mangaId=" .. url_encode(mangaId)
        .. "&chapterId=" .. url_encode(chapterId), 20000)
    local pages = data and data.readChapter and data.readChapter.pages
    if type(pages) ~= "table" then
        log_error("atsu: no pages in /api/read/chapter for " .. tostring(url))
        return {}
    end

    -- pages[].number is the 0-based page order
    table.sort(pages, function(a, b)
        return (tonumber(a.number) or 0) < (tonumber(b.number) or 0)
    end)

    local out, seen = {}, {}
    for _, p in ipairs(pages) do
        local src = mediaUrl(p.image)
        if src and not seen[src] then
            seen[src] = true
            table.insert(out, src)
        end
    end
    return out
end

-- Legacy fallback for app builds without page-list support.
function getChapterText(html, url)
    local rows = {}
    for _, src in ipairs(getPageList(html, url)) do
        rows[#rows + 1] = '<img src="' .. src:gsub("&", "&amp;") .. '">'
    end
    return table.concat(rows, "\n")
end
