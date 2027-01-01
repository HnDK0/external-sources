-- ── Metadata ──

id           = "shinigami"
name         = "Shinigami"
version      = "1.0.0"
baseUrl      = "https://s2.shinigami.mx/"
language     = "id"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/shinigami.webp"
content_type = "manga"
search_filters = true

-- New app builds show rating and topRightBadge together in one row and expose
-- this capability flag. Older builds let topRightBadge hide the rating, so
-- there we keep the rating (which has priority) and omit the type badge.
local DUAL_BADGE = rawget(_G, "card_badge_with_rating") == true

-- JSON API of the site (the site itself is an SPA that calls this API).
local apiBase = "https://api.shinigami.io/v1/"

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

-- App's image loader treats AVIF as undecodable; route only .avif URLs through
-- WordPress Photon (i0.wp.com) which re-encodes them to webp/jpeg. Other URLs
-- keep their original form.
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

-- One JSON call to the API; nil on HTTP / JSON / retcode failure (logged).
local function apiGet(path, label)
    local r = http_get(apiBase .. path, { headers = { ["Accept"] = "application/json" } })
    if not r.success then
        log_error("shinigami " .. label .. ": http " .. tostring(r.code))
        return nil
    end
    local d = json_parse(r.body)
    if type(d) ~= "table" then
        log_error("shinigami " .. label .. ": json_parse failed: " .. string.sub(tostring(r.body), 1, 200))
        return nil
    end
    if d.retcode ~= nil and d.retcode ~= 0 then
        log_error("shinigami " .. label .. ": retcode " .. tostring(d.retcode) .. " " .. tostring(d.message))
        return nil
    end
    return d
end

-- ── Catalog ──

local PAGE_SIZE = 30

local BOOK_STATUS = { [1] = "Ongoing", [2] = "Completed", [3] = "Hiatus" }

local function formatNumber(v)
    local n = tonumber(v)
    if not n then return string_clean(tostring(v or "")) end
    -- 945 → "945", 945.0 → "945", 12.5 → "12.5"
    return (tostring(n):gsub("%.0+$", ""))
end

local function listItem(m)
    if type(m) ~= "table" then return nil end
    local mid = m.manga_id
    if type(mid) ~= "string" or mid == "" then return nil end
    local title = type(m.title) == "string" and string_clean(m.title) or ""
    if title == "" then return nil end

    local cover = m.cover_portrait_url
    if type(cover) ~= "string" or cover == "" then cover = m.cover_image_url end

    local item = {
        title = title,
        -- UNVERIFIED: SPA book URL format comes from the extension contract;
        -- the site is geo-blocked from this machine, live 403.
        url   = baseUrl .. "series/" .. mid,
    }
    if type(cover) == "string" and cover ~= "" then
        item.cover = imageUrl(cover)
    end

    local rating = tonumber(m.user_rate)
    if rating and rating > 0 and rating <= 10 then
        item.rating = string.format("%.1f/10", rating)
    end
    -- The app draws the rating (yellow star); the type is a separate badge
    -- beside it when the app build supports that.
    if DUAL_BADGE or not item.rating then
        local tax = m.taxonomy
        local fmt = type(tax) == "table" and type(tax.Format) == "table" and tax.Format[1] or nil
        if type(fmt) == "table" and type(fmt.name) == "string" and fmt.name ~= "" then
            item.topRightBadge = fmt.name
        end
    end

    local status = BOOK_STATUS[tonumber(m.status)]
    if status then
        item.bottomLeftBadge = status
    end
    if m.latest_chapter_number ~= nil then
        local num = formatNumber(m.latest_chapter_number)
        if num ~= "" then
            item.bottomRightBadge = "Ch " .. num
        end
    end
    return item
end

local function fetchList(params, label)
    local d = apiGet("manga/list?" .. params, label)
    if not d or type(d.data) ~= "table" then
        if d then log_error("shinigami " .. label .. ": no data array") end
        return { items = {}, hasNext = false }
    end

    local items = {}
    for _, m in ipairs(d.data) do
        local item = listItem(m)
        if item then items[#items + 1] = item end
    end

    local hasNext
    if type(d.meta) == "table" and d.meta.has_next ~= nil then
        hasNext = d.meta.has_next == true
    else
        hasNext = #items > 0
    end
    return { items = items, hasNext = hasNext }
end

function getCatalogList(index)
    local offset = (tonumber(index) or 0) * PAGE_SIZE
    return fetchList("offset=" .. offset .. "&limit=" .. PAGE_SIZE .. "&sort=latest&sort_order=desc", "getCatalogList")
end

function getCatalogSearch(index, query)
    local offset = (tonumber(index) or 0) * PAGE_SIZE
    return fetchList("q=" .. url_encode(tostring(query or "")) .. "&offset=" .. offset
        .. "&limit=" .. PAGE_SIZE .. "&sort=latest&sort_order=desc", "getCatalogSearch")
end

-- UNVERIFIED: filter query params follow the maintained keiyoushi extension (Filters.kt);
-- the API is geo-blocked from the dev machine.

function getFilterList()
    return {
        {
            type             = "sort",
            key              = "sort",
            label            = "Sort By",
            defaultValue     = "latest",
            defaultAscending = false,
            options = {
                { value = "latest",    label = "Latest Updates" },
                { value = "new_manga", label = "New Series" },
                { value = "popularity", label = "Popularity" },
                { value = "rating",    label = "Rating" },
                { value = "title",     label = "A-Z" },
            }
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options = {
                { value = "",          label = "All" },
                { value = "ongoing",   label = "Ongoing" },
                { value = "completed", label = "Completed" },
                { value = "hiatus",    label = "Hiatus" },
            }
        },
        {
            type  = "checkbox",
            key   = "format",
            label = "Format",
            options = {
                { value = "manga",   label = "Manga" },
                { value = "manhwa",  label = "Manhwa" },
                { value = "manhua",  label = "Manhua" },
            }
        },
        {
            type  = "checkbox",
            key   = "type",
            label = "Type",
            options = {
                { value = "project", label = "Project" },
                { value = "mirror",  label = "Mirror" },
            }
        },
        {
            type  = "checkbox",
            key   = "genre",
            label = "Genre",
            options = {
                { value = "action", label = "Action" },
                { value = "adult", label = "Adult" },
                { value = "adventure", label = "Adventure" },
                { value = "boys-love", label = "Boys' Love" },
                { value = "comedy", label = "Comedy" },
                { value = "crime", label = "Crime" },
                { value = "demon", label = "Demon" },
                { value = "drama", label = "Drama" },
                { value = "ecchi", label = "Ecchi" },
                { value = "fantasy", label = "Fantasy" },
                { value = "game", label = "Game" },
                { value = "girls-love", label = "Girls' Love" },
                { value = "harem", label = "Harem" },
                { value = "historical", label = "Historical" },
                { value = "horror", label = "Horror" },
                { value = "isekai", label = "Isekai" },
                { value = "josei-genre", label = "Josei" },
                { value = "magic", label = "Magic" },
                { value = "martial-arts", label = "Martial Arts" },
                { value = "mature", label = "Mature" },
                { value = "medical", label = "Medical" },
                { value = "murim", label = "Murim" },
                { value = "mystery", label = "Mystery" },
                { value = "philosophical", label = "Philosophical" },
                { value = "psychological", label = "Psychological" },
                { value = "romance", label = "Romance" },
                { value = "school-life", label = "School Life" },
                { value = "sci-fi", label = "Sci-fi" },
                { value = "seinen", label = "Seinen" },
                { value = "shoujo", label = "Shoujo" },
                { value = "shounen", label = "Shounen" },
                { value = "slice-of-life", label = "Slice of Life" },
                { value = "smut", label = "Smut" },
                { value = "sports", label = "Sports" },
                { value = "supernatural", label = "Supernatural" },
                { value = "thriller", label = "Thriller" },
                { value = "tragedy", label = "Tragedy" },
                { value = "wuxia", label = "Wuxia" },
            }
        },
        {
            type  = "checkbox",
            key   = "theme",
            label = "Theme",
            options = {
                { value = "aliens", label = "Aliens" },
                { value = "animals", label = "Animals" },
                { value = "cooking-2", label = "Cooking" },
                { value = "cultivation", label = "Cultivation" },
                { value = "delinquents", label = "Delinquents" },
                { value = "demons-2", label = "Demons" },
                { value = "ghosts", label = "Ghosts" },
                { value = "harem-2", label = "Harem" },
                { value = "loli", label = "Loli" },
                { value = "mafia", label = "Mafia" },
                { value = "magic-2", label = "Magic" },
                { value = "military", label = "Military" },
                { value = "monster-girls", label = "Monster Girls" },
                { value = "monsters", label = "Monsters" },
                { value = "office-workers", label = "Office Workers" },
                { value = "post-apocalyptic", label = "Post-Apocalyptic" },
                { value = "regression-2", label = "Regression" },
                { value = "reincarnation", label = "Reincarnation" },
                { value = "revenge-2", label = "Revenge" },
                { value = "shota", label = "Shota" },
                { value = "survival", label = "Survival" },
                { value = "system-status-window", label = "System/Status Window" },
                { value = "time-travel", label = "Time Travel" },
                { value = "vampires", label = "Vampires" },
                { value = "video-games", label = "Video Games" },
                { value = "villainess", label = "Villainess" },
                { value = "villain-protagonist", label = "Villain Protagonist" },
                { value = "virtual-reality", label = "Virtual Reality" },
                { value = "zombies", label = "Zombies" },
            }
        },
        {
            type         = "select",
            key          = "min_chapters",
            label        = "Chapters",
            defaultValue = "",
            options = {
                { value = "",    label = "All" },
                { value = "10",  label = "10+" },
                { value = "50",  label = "50+" },
                { value = "100", label = "100+" },
                { value = "200", label = "200+" },
            }
        },
        {
            type  = "checkbox",
            key   = "subformat",
            label = "Subformat",
            options = {
                { value = "long-strip",   label = "Long Strip" },
                { value = "web-comic",    label = "Web Comic" },
                { value = "adaptation-2", label = "Adaptation" },
                { value = "full-color",   label = "Full Color" },
            }
        },
    }
end

local FILTER_LISTS = { "format", "type", "genre", "theme", "subformat" }

-- Scalar filter value: the app may pass a bare string or a one-element list.
local function scalar(v)
    if type(v) == "table" then
        for _, x in ipairs(v) do
            if x ~= nil and tostring(x) ~= "" then return tostring(x) end
        end
        return ""
    end
    if v == nil then return "" end
    return tostring(v)
end

local function joinedValues(inc)
    local vals = {}
    local list = inc
    if type(list) == "string" then list = { list } end
    if type(list) == "table" then
        for _, v in ipairs(list) do
            local s = tostring(v)
            if s ~= "" then vals[#vals + 1] = url_encode(s) end
        end
    end
    return table.concat(vals, ",")
end

function getCatalogFiltered(index, filters)
    filters = filters or {}

    local q = scalar(filters._query)

    local sort = scalar(filters["sort"])
    if sort == "" then sort = "latest" end
    local asc = scalar(filters["sort_ascending"]) == "true"
    local offset = (tonumber(index) or 0) * PAGE_SIZE

    local parts = {
        "offset=" .. offset,
        "limit=" .. PAGE_SIZE,
        "sort=" .. url_encode(sort),
        "sort_order=" .. (asc and "asc" or "desc"),
    }

    if q ~= "" then
        parts[#parts + 1] = "q=" .. url_encode(q)
    end

    local status = scalar(filters["status"])
    if status ~= "" then
        parts[#parts + 1] = "status=" .. url_encode(status)
    end

    for _, key in ipairs(FILTER_LISTS) do
        local joined = joinedValues(filters[key .. "_included"])
        if joined ~= "" then
            parts[#parts + 1] = key .. "=" .. joined
        end
    end

    local minChapters = scalar(filters["min_chapters"])
    if minChapters ~= "" then
        parts[#parts + 1] = "min_chapters=" .. url_encode(minChapters)
    end

    return fetchList(table.concat(parts, "&"), "getCatalogFiltered")
end

-- ── Book details ──

-- All getBook* are called in parallel → cache the detail response per book id.
local detailCache = {}

local function bookId(bookUrl)
    return tostring(bookUrl or ""):match("/series/([^/?#]+)")
end

local function bookDetail(bookUrl)
    local id = bookId(bookUrl)
    if not id then
        log_error("shinigami: no series id in " .. tostring(bookUrl))
        return nil
    end
    if detailCache[id] then return detailCache[id] end
    local d = apiGet("manga/detail/" .. id, "bookDetail")
    if not d or type(d.data) ~= "table" then
        if d then log_error("shinigami bookDetail: no data object for " .. id) end
        return nil
    end
    detailCache[id] = d.data
    return d.data
end

local function coverOf(data)
    local cover = data.cover_portrait_url
    if type(cover) ~= "string" or cover == "" then cover = data.cover_image_url end
    if type(cover) ~= "string" or cover == "" then return nil end
    return imageUrl(cover)
end

function getBookTitle(bookUrl)
    local data = bookDetail(bookUrl)
    if not data or type(data.title) ~= "string" then return nil end
    local title = string_clean(data.title)
    return title ~= "" and title or nil
end

function getBookCoverImageUrl(bookUrl)
    local data = bookDetail(bookUrl)
    if not data then return nil end
    return coverOf(data)
end

function getBookDescription(bookUrl)
    local data = bookDetail(bookUrl)
    if not data or type(data.description) ~= "string" then return nil end
    local text = string_clean(data.description)
    return text ~= "" and text or nil
end

function getBookAuthor(bookUrl)
    local data = bookDetail(bookUrl)
    local tax = data and data.taxonomy
    local authors = type(tax) == "table" and type(tax.Author) == "table" and tax.Author or nil
    if not authors then return nil end
    local names = {}
    for _, a in ipairs(authors) do
        if type(a) == "table" and type(a.name) == "string" and a.name ~= "" then
            names[#names + 1] = a.name
        end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

function getBookGenres(bookUrl)
    local data = bookDetail(bookUrl)
    local tax = data and data.taxonomy
    local genres = type(tax) == "table" and type(tax.Genre) == "table" and tax.Genre or nil
    if not genres then return {} end
    local out, seen = {}, {}
    for _, g in ipairs(genres) do
        local name = type(g) == "table" and type(g.name) == "string" and string_clean(g.name) or ""
        if name ~= "" and not seen[name] then
            seen[name] = true
            out[#out + 1] = name
        end
    end
    return out
end

function getBookStatus(bookUrl)
    local data = bookDetail(bookUrl)
    if not data then return nil end
    return BOOK_STATUS[tonumber(data.status)]
end

function getBookRating(bookUrl)
    local data = bookDetail(bookUrl)
    if not data then return nil end
    local score = tonumber(data.weighted_score)
    if not score or score <= 0 then return nil end
    return string.format("%.1f/10", score)
end

function getBookLastUpdate(bookUrl)
    local data = bookDetail(bookUrl)
    local t = data and data.latest_chapter_time
    if type(t) ~= "string" or t == "" then return nil end
    return LIB("meta").normalizeDate(t)
end

-- ── Chapter list ──

local CHAPTER_PAGE_CAP = 100

function getChapterList(bookUrl)
    local id = bookId(bookUrl)
    if not id then return {} end

    local records, seen = {}, {}
    local cursor, seq = nil, 0
    for _ = 1, CHAPTER_PAGE_CAP do
        local path = "chapter/" .. id .. "/list?limit=100&sort_order=asc"
        if cursor then path = path .. "&cursor=" .. url_encode(cursor) end
        local d = apiGet(path, "getChapterList")
        if not d or type(d.data) ~= "table" then break end

        local added = 0
        for _, ch in ipairs(d.data) do
            local cid = type(ch) == "table" and ch.chapter_id or nil
            if type(cid) == "string" and cid ~= "" and not seen[cid] then
                seen[cid] = true
                added = added + 1
                seq = seq + 1
                local num = tonumber(ch.chapter_number)
                local title = "Chapter " .. formatNumber(ch.chapter_number)
                local sub = type(ch.chapter_title) == "string" and string_clean(ch.chapter_title) or ""
                if sub ~= "" then title = title .. " " .. sub end
                records[#records + 1] = {
                    num   = num,
                    seq   = seq,
                    entry = {
                        title = title,
                        -- UNVERIFIED: SPA chapter URL format comes from the extension contract.
                        url   = baseUrl .. "chapter/" .. cid,
                    },
                }
            end
        end

        local meta = type(d.meta) == "table" and d.meta or {}
        if meta.has_next ~= true or type(meta.next_cursor) ~= "string" or meta.next_cursor == "" then break end
        if added == 0 then break end
        cursor = meta.next_cursor
    end

    -- Belt and braces: the API is asked for asc, but sort by chapter number anyway.
    table.sort(records, function(a, b)
        if a.num and b.num and a.num ~= b.num then return a.num < b.num end
        return a.seq < b.seq
    end)

    local chapters = {}
    for _, rec in ipairs(records) do chapters[#chapters + 1] = rec.entry end
    return chapters
end

function getChapterListHash(bookUrl)
    -- Direct http_get (no cache): the hash must reflect newly added chapters.
    local id = bookId(bookUrl)
    if not id then return nil end
    local d = apiGet("chapter/" .. id .. "/list?limit=1&sort_order=desc", "getChapterListHash")
    if not d or type(d.data) ~= "table" then return nil end
    local first = d.data[1]
    if type(first) ~= "table" or type(first.chapter_id) ~= "string" or first.chapter_id == "" then
        return nil
    end
    if first.chapter_number ~= nil then
        return first.chapter_id .. ":" .. tostring(first.chapter_number)
    end
    return first.chapter_id
end

-- ── Chapter pages ──

local function joinUrl(base, path)
    if path == "" then return base end
    if base:sub(-1) == "/" and path:sub(1, 1) == "/" then return base .. path:sub(2) end
    if base:sub(-1) ~= "/" and path:sub(1, 1) ~= "/" then return base .. "/" .. path end
    return base .. path
end

function getPageList(html, url)
    local cid = tostring(url or ""):match("/chapter/([^/?#]+)")
    if not cid then
        log_error("shinigami: no chapter id in " .. tostring(url))
        return {}
    end

    local d = apiGet("chapter/detail/" .. cid, "getPageList")
    if not d then return {} end
    local data = d.data
    local chapter = type(data) == "table" and data.chapter or nil
    if type(chapter) ~= "table" or type(chapter.data) ~= "table" then
        log_error("shinigami: unexpected chapter detail for " .. cid)
        return {}
    end

    local base = type(data.base_url) == "string" and data.base_url or ""
    if base == "" then
        log_error("shinigami: no base_url for chapter " .. cid)
        return {}
    end
    local path = type(chapter.path) == "string" and chapter.path or ""
    local prefix = joinUrl(base, path)

    local pages, seen = {}, {}
    for _, name in ipairs(chapter.data) do
        if type(name) == "string" and name ~= "" then
            local u = imageUrl(prefix .. name)
            if u and not seen[u] then
                seen[u] = true
                pages[#pages + 1] = u
            end
        end
    end
    if #pages == 0 then
        log_error("shinigami: no page images for chapter " .. tostring(url))
    end
    return pages
end

-- ── Chapter text (manga: legacy fallback for builds without getPageList) ──

function getChapterText(html, url)
    local imgs = {}
    for _, src in ipairs(getPageList(html, url)) do
        table.insert(imgs, '<img src="' .. src:gsub("&", "&amp;") .. '">')
    end
    return table.concat(imgs, "\n")
end
