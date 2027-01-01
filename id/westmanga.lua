-- ── Metadata ──

id       = "westmanga"
name     = "Westmanga"
version  = "1.0.0"
baseUrl  = "https://v1.westmanga.my/"
language = "id"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/westmanga.webp"
content_type = "manga"
search_filters = true

-- New app builds show rating and topRightBadge together in one row and expose
-- this capability flag. Older builds let topRightBadge hide the rating, so
-- there we keep the rating (which has priority) and omit the type badge.
local DUAL_BADGE = rawget(_G, "card_badge_with_rating") == true

-- ── Helpers ──

-- Old builds ship no require_lib: keep the plugin loadable (a top-level error
-- would drop it from the source list) and fail with a visible message on the
-- first call instead. Shared libs load lazily and are cached per session.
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

local function absUrl(href)
    return LIB("urls").absUrl(baseUrl, href)
end

-- The app's image loader treats AVIF as undecodable, and a few Westmanga
-- covers are uploaded as .avif only. WordPress Photon (i0.wp.com) re-encodes
-- them to webp/jpeg; non-AVIF covers/pages keep their original URL.
local function imageUrl(href)
    if type(href) ~= "string" or href == "" then return nil end
    local url = absUrl(href)
    local path = url:match("^([^?#]+)") or url
    if path:lower():sub(-5) == ".avif" then
        local tail = url:sub(#path + 1)
        return "https://i0.wp.com/" .. path:gsub("^https?://", "") .. tail
    end
    return url
end

-- ── API with visit-token ──

-- Every /api/* call needs X-WM-Visit. The token comes from /api/visit-token,
-- is tied to the client IP and expires in about an hour.
local visitToken, visitExpiry = nil, 0

-- Parsed comic detail keyed by slug: parallel getBook* calls share one request.
local detailCache = {}

-- Measured 2027-01-01 with curl: the site WAF returns 403 "Sorry, you have
-- been blocked" for /api/* unless the request carries the site's Origin
-- (Referer alone and no headers both gave 403, Origin alone gave 200).
local apiOrigin = baseUrl:gsub("/$", "")

local function fetchToken()
    local r = http_get(baseUrl .. "api/visit-token",
        { headers = { ["Accept"] = "application/json" } })
    if not r.success then
        log_error("visit-token failed code=" .. tostring(r.code))
        return false
    end
    local data = json_parse(r.body)
    if type(data) ~= "table" or type(data.token) ~= "string" or data.token == "" then
        log_error("visit-token: unexpected response " .. string.sub(tostring(r.body), 1, 200))
        return false
    end
    visitToken = data.token
    visitExpiry = tonumber(data.expires_at) or (os.time() + 3000)
    return true
end

local function apiGet(path)
    if not visitToken or os.time() >= visitExpiry - 60 then
        if not fetchToken() then return nil end
    end

    local function request()
        return http_get(baseUrl .. path, {
            headers = {
                ["X-WM-Visit"] = visitToken,
                ["Accept"] = "application/json",
                ["Origin"] = apiOrigin,
            },
        })
    end

    local r = request()
    if not r.success and r.code == 403 then
        -- Stale token or rotated secret: clear and retry once with a fresh token.
        visitToken, visitExpiry = nil, 0
        if fetchToken() then r = request() end
    end
    if not r.success then
        log_error("api failed: " .. path .. " code=" .. tostring(r.code))
        return nil
    end
    local data = json_parse(r.body)
    if type(data) ~= "table" then
        log_error("api: json_parse failed for " .. path)
        return nil
    end
    return data
end

-- ── Catalog ──

local COUNTRY_BADGE = { JP = "Manga", KR = "Manhwa", CN = "Manhua" }

local STATUS_LABEL = { ongoing = "Ongoing", completed = "Completed", hiatus = "Hiatus" }

local function parseItems(data)
    local list = data.data
    local items = {}
    if type(list) ~= "table" then return items end
    for _, it in ipairs(list) do
        local slug = it.slug
        if type(slug) == "string" and slug ~= "" and type(it.title) == "string" and it.title ~= "" then
            local item = {
                title = string_clean(it.title),
                url   = baseUrl .. "comic/" .. slug,
            }
            if type(it.cover) == "string" and it.cover ~= "" then
                item.cover = imageUrl(it.cover)
            end
            local rating = tonumber(it.rating)
            if rating and rating > 0 and rating <= 10 then
                item.rating = string.format("%.1f/10", rating)
            end
            -- The app draws the rating (yellow star); the type is a separate
            -- badge beside it when the app build supports that.
            local badge = COUNTRY_BADGE[it.country_id]
            if badge and (DUAL_BADGE or not item.rating) then item.topRightBadge = badge end
            local status = type(it.status) == "string" and STATUS_LABEL[string.lower(string_clean(it.status))] or nil
            if status then item.bottomLeftBadge = status end
            local last = type(it.lastChapters) == "table" and it.lastChapters[1] or nil
            local num = last and last.number
            if num ~= nil and tostring(num) ~= "" then
                item.bottomRightBadge = "Ch " .. tostring(num)
            end
            table.insert(items, item)
        end
    end
    return items
end

local function hasNextPage(data, items)
    local pag = data.paginator
    if type(pag) == "table" then
        local cur, last = tonumber(pag.current_page), tonumber(pag.last_page)
        if cur and last then return cur < last end
    end
    return #items > 0
end

function getCatalogList(index)
    local page = (index or 0) + 1
    local data = apiGet("api/contents?page=" .. page .. "&per_page=40&project=false")
    if not data then return { items = {}, hasNext = false } end
    local items = parseItems(data)
    return { items = items, hasNext = hasNextPage(data, items) }
end

function getCatalogSearch(index, query)
    local page = (index or 0) + 1
    local path = "api/contents?q=" .. LIB("catalog").urlEncode(query or "")
        .. "&page=" .. page .. "&per_page=40&project=false"
    local data = apiGet(path)
    if not data then return { items = {}, hasNext = false } end
    local items = parseItems(data)
    return { items = items, hasNext = hasNextPage(data, items) }
end

-- ── Catalog filters ──

-- 86 genres, verified live 2027-01-01 from GET api/genre.
local GENRE_OPTIONS = {
    { value = "344", label = "4-Koma" },
    { value = "13", label = "Action" },
    { value = "2279", label = "Adult" },
    { value = "4", label = "Adventure" },
    { value = "1494", label = "Anthology" },
    { value = "5", label = "Comedy" },
    { value = "2028", label = "Comedy. Ecchi" },
    { value = "54", label = "Cooking" },
    { value = "856", label = "Crime" },
    { value = "1306", label = "Crossdressing" },
    { value = "1318", label = "Demon" },
    { value = "64", label = "Demons" },
    { value = "6", label = "Drama" },
    { value = "14", label = "Ecchi" },
    { value = "1837", label = "Ecchi. Comedy" },
    { value = "7", label = "Fantasy" },
    { value = "36", label = "Game" },
    { value = "149", label = "Gender Bender" },
    { value = "157", label = "Genderswap" },
    { value = "1843", label = "genre drama" },
    { value = "1579", label = "Ghosts" },
    { value = "56", label = "Gore" },
    { value = "812", label = "Gyaru" },
    { value = "17", label = "Harem" },
    { value = "44", label = "Historical" },
    { value = "211", label = "Horror" },
    { value = "20", label = "Isekai" },
    { value = "742", label = "Isekai Action" },
    { value = "164", label = "Josei" },
    { value = "5917", label = "Long Strip" },
    { value = "65", label = "Magic" },
    { value = "1527", label = "Magical Girls" },
    { value = "268", label = "Manga" },
    { value = "32", label = "Manhua" },
    { value = "754", label = "Martial Art" },
    { value = "8", label = "Martial arts" },
    { value = "22", label = "Mecha" },
    { value = "704", label = "Medical" },
    { value = "1576", label = "Military" },
    { value = "2994", label = "mons" },
    { value = "1744", label = "Monster" },
    { value = "1714", label = "Monster girls" },
    { value = "91", label = "Monsters" },
    { value = "457", label = "Music" },
    { value = "30", label = "Mystery" },
    { value = "2956", label = "Ninja" },
    { value = "5002", label = "Novel" },
    { value = "1501", label = "Office Workers" },
    { value = "405", label = "Oneshot" },
    { value = "2894", label = "Philosophical" },
    { value = "2148", label = "Police" },
    { value = "313", label = "Project" },
    { value = "23", label = "Psychological" },
    { value = "5476", label = "Regression" },
    { value = "57", label = "Reincarnation" },
    { value = "1532", label = "Reverse Harem" },
    { value = "15", label = "Romance" },
    { value = "102", label = "School" },
    { value = "9", label = "School life" },
    { value = "33", label = "Sci fi" },
    { value = "18", label = "Seinen" },
    { value = "1525", label = "SeinenAction" },
    { value = "1070", label = "Shotacon" },
    { value = "110", label = "Shoujo" },
    { value = "113", label = "Shoujo Ai" },
    { value = "10", label = "Shounen" },
    { value = "776", label = "Si-fi" },
    { value = "11", label = "Slice of Life" },
    { value = "586", label = "Smut" },
    { value = "103", label = "Sports" },
    { value = "274", label = "Super Power" },
    { value = "34", label = "Supernatural" },
    { value = "2794", label = "Survival" },
    { value = "181", label = "Suspense" },
    { value = "3088", label = "System" },
    { value = "170", label = "Thriller" },
    { value = "1592", label = "Time Travel" },
    { value = "92", label = "Tragedy" },
    { value = "1050", label = "Urban" },
    { value = "160", label = "Vampire" },
    { value = "1093", label = "Video Games" },
    { value = "2831", label = "Villainess" },
    { value = "2490", label = "Virtual Reality" },
    { value = "486", label = "Webtoons" },
    { value = "357", label = "Yuri" },
    { value = "377", label = "Zombies" },
}

-- A select value may arrive as a bare string or as a one-item list.
local function filterValue(v)
    if type(v) == "table" then
        for _, x in ipairs(v) do
            if type(x) == "string" and x ~= "" then return x end
        end
        return ""
    end
    if type(v) == "string" then return v end
    return ""
end

function getFilterList()
    return {
        {
            type = "select",
            key = "orderBy",
            label = "Order",
            defaultValue = "Default",
            options = {
                { value = "Default", label = "Default" },
                { value = "Az", label = "A-Z" },
                { value = "Za", label = "Z-A" },
                { value = "Update", label = "Update" },
                { value = "Added", label = "Added" },
                { value = "Popular", label = "Popular" },
            },
        },
        {
            type = "select",
            key = "status",
            label = "Status",
            defaultValue = "",
            options = {
                { value = "", label = "All" },
                { value = "Ongoing", label = "Ongoing" },
                { value = "Completed", label = "Completed" },
                { value = "Hiatus", label = "Hiatus" },
            },
        },
        {
            type = "select",
            key = "country",
            label = "Type",
            defaultValue = "",
            options = {
                { value = "", label = "All" },
                { value = "JP", label = "Manga" },
                { value = "KR", label = "Manhwa" },
                { value = "CN", label = "Manhua" },
            },
        },
        {
            type = "select",
            key = "color",
            label = "Color",
            defaultValue = "",
            options = {
                { value = "", label = "All" },
                { value = "Colored", label = "Colored" },
                { value = "Uncolored", label = "Uncolored" },
            },
        },
        {
            type = "checkbox",
            key = "genre",
            label = "Genre",
            options = GENRE_OPTIONS,
        },
    }
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local page = (index or 0) + 1
    local params = {}

    local q = filterValue(filters._query)
    if q ~= "" then
        table.insert(params, "q=" .. LIB("catalog").urlEncode(q))
    end
    local genres = filters.genre_included
    if type(genres) == "table" then
        for _, v in ipairs(genres) do
            local g = tostring(v)
            if g ~= "" then
                table.insert(params, "genre[]=" .. LIB("catalog").urlEncode(g))
            end
        end
    end
    local status = filterValue(filters.status)
    if status ~= "" then table.insert(params, "status=" .. LIB("catalog").urlEncode(status)) end
    local orderBy = filterValue(filters.orderBy)
    if orderBy ~= "" and orderBy ~= "Default" then
        table.insert(params, "orderBy=" .. LIB("catalog").urlEncode(orderBy))
    end
    local country = filterValue(filters.country)
    if country ~= "" then table.insert(params, "country=" .. LIB("catalog").urlEncode(country)) end
    local color = filterValue(filters.color)
    if color ~= "" then table.insert(params, "color=" .. LIB("catalog").urlEncode(color)) end
    table.insert(params, "page=" .. page .. "&per_page=40&project=false")

    local data = apiGet("api/contents?" .. table.concat(params, "&"))
    if not data then return { items = {}, hasNext = false } end
    local items = parseItems(data)
    return { items = items, hasNext = hasNextPage(data, items) }
end

-- ── Book details ──


local function bookSlug(bookUrl)
    return (bookUrl or ""):match("/comic/([^/?#]+)")
end

local function loadDetail(bookUrl)
    local slug = bookSlug(bookUrl)
    if not slug then
        log_error("westmanga: no comic slug in " .. tostring(bookUrl))
        return nil
    end
    if detailCache[slug] then return detailCache[slug] end
    local resp = apiGet("api/comic/" .. slug)
    local data = type(resp) == "table" and resp.data or nil
    if type(data) ~= "table" then
        log_error("westmanga: comic detail returned no data for " .. slug)
        return nil
    end
    detailCache[slug] = data
    return data
end

function getBookTitle(bookUrl)
    local d = loadDetail(bookUrl)
    if not d or type(d.title) ~= "string" or d.title == "" then return nil end
    return string_clean(d.title)
end

function getBookCoverImageUrl(bookUrl)
    local d = loadDetail(bookUrl)
    if not d or type(d.cover) ~= "string" or d.cover == "" then return nil end
    return imageUrl(d.cover)
end

function getBookDescription(bookUrl)
    local d = loadDetail(bookUrl)
    if not d or type(d.sinopsis) ~= "string" or d.sinopsis == "" then return nil end
    -- html_text keeps <p>/<br/> as paragraph breaks; string_trim keeps them
    -- (string_clean would collapse the whole synopsis into one line).
    local text = string_trim(html_text(d.sinopsis))
    if text == "" then return nil end
    return text
end

function getBookAuthor(bookUrl)
    local d = loadDetail(bookUrl)
    if not d or type(d.author) ~= "string" then return nil end
    local author = string_clean(d.author)
    if author == "" then return nil end
    return author
end

function getBookGenres(bookUrl)
    local d = loadDetail(bookUrl)
    if not d or type(d.genres) ~= "table" then return {} end
    local names = {}
    for _, g in ipairs(d.genres) do
        if type(g) == "table" and type(g.name) == "string" then
            table.insert(names, g.name)
        end
    end
    return LIB("meta").collectGenres(names, { clean = true })
end

function getBookStatus(bookUrl)
    local d = loadDetail(bookUrl)
    if not d or type(d.status) ~= "string" then return nil end
    local s = string_clean(d.status)
    if s == "" then return nil end
    return STATUS_LABEL[s] or s
end

function getBookRating(bookUrl)
    local d = loadDetail(bookUrl)
    local rating = d and tonumber(d.rating)
    if not rating or rating <= 0 then return nil end
    return string.format("%.1f/10", rating)
end

function getBookLastUpdate(bookUrl)
    local d = loadDetail(bookUrl)
    local newest = d and type(d.chapters) == "table" and d.chapters[1] or nil
    local t = newest and type(newest.updated_at) == "table" and tonumber(newest.updated_at.time) or nil
    if not t then return nil end
    local ok, date = pcall(os.date, "%Y-%m-%d", t)
    return ok and date or nil
end

-- ── Chapter list ──

-- Numbers can carry editor marks ("29.1-fix", "39..5", "24fix"); take the
-- leading numeric part so ordering matches the site's semantic order.
local function chapterNumber(v)
    if type(v) == "number" then return v end
    if type(v) ~= "string" then return nil end
    local int, frac = v:match("^%s*(%d+)%.*(%d*)")
    if not int then return nil end
    if frac ~= "" then return tonumber(int .. "." .. frac) end
    return tonumber(int)
end

function getChapterList(bookUrl)
    local slug = bookSlug(bookUrl)
    if not slug then
        log_error("westmanga: no comic slug in " .. tostring(bookUrl))
        return {}
    end
    -- Direct request: detailCache would hide new chapters after the hash changed.
    local resp = apiGet("api/comic/" .. slug)
    local d = type(resp) == "table" and resp.data or nil
    if type(d) ~= "table" or type(d.chapters) ~= "table" then
        log_error("westmanga: chapter list returned no data for " .. slug)
        return {}
    end
    detailCache[slug] = d

    -- Site order is newest-first; sort ascending by number. For equal numbers
    -- (partial releases/fixes) reverse site order so older entries come first.
    local list, seen = {}, {}
    for i, ch in ipairs(d.chapters) do
        local chapterSlug = ch.slug
        if type(chapterSlug) == "string" and chapterSlug ~= "" and not seen[chapterSlug] then
            seen[chapterSlug] = true
            table.insert(list, {
                title = "Chapter " .. tostring(ch.number or ""),
                url   = baseUrl .. "view/" .. chapterSlug,
                num   = chapterNumber(ch.number),
                idx   = i,
            })
        end
    end
    table.sort(list, function(a, b)
        if a.num ~= nil and b.num ~= nil then
            if a.num ~= b.num then return a.num < b.num end
        elseif a.num ~= nil then
            return true
        elseif b.num ~= nil then
            return false
        end
        return a.idx > b.idx
    end)
    for _, c in ipairs(list) do
        c.num = nil
        c.idx = nil
    end
    return list
end

function getChapterListHash(bookUrl)
    -- Direct request (apiGet is not cached): detailCache would hide new chapters.
    local slug = bookSlug(bookUrl)
    if not slug then return "" end
    local resp = apiGet("api/comic/" .. slug)
    local data = type(resp) == "table" and resp.data or nil
    local chapters = type(data) == "table" and data.chapters or nil
    if type(chapters) ~= "table" or #chapters == 0 then return "" end
    return tostring(chapters[1].id) .. ":" .. tostring(#chapters)
end

-- ── Chapter pages ──

function getPageList(html, url)
    local slug = (url or ""):match("/view/([^/?#]+)")
    if not slug then
        log_error("westmanga: no chapter slug in " .. tostring(url))
        return {}
    end
    local resp = apiGet("api/v/" .. slug)
    local data = type(resp) == "table" and resp.data or nil
    local images = type(data) == "table" and data.images or nil
    if type(images) ~= "table" then
        log_error("westmanga: chapter api returned no images for " .. slug)
        return {}
    end

    local pages, seen = {}, {}
    for _, src in ipairs(images) do
        if type(src) == "string" and src ~= "" then
            local u = imageUrl(src)
            if u and u ~= "" and not seen[u] then
                seen[u] = true
                table.insert(pages, u)
            end
        end
    end
    if #pages == 0 then
        log_error("westmanga: no page images found for " .. tostring(url))
    end
    return pages
end

function getChapterText(html, url)
    local out = {}
    for _, src in ipairs(getPageList(html, url)) do
        table.insert(out, '<img src="' .. src:gsub("&", "&amp;") .. '">')
    end
    return table.concat(out, "\n")
end
