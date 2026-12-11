-- ── Metadata ─────────────────────────────────────────────────────────────────
-- NovelPia (Free) — Korean web novels, server-rendered. Only the free
-- 자유연재 section: catalog /freestory, search novel_type=2. A separate full
-- plugin can reuse the notes below for the paid PLUS works.
--   Catalog  : /freestory/<status>/<sort>/<page>/all/  (30 cards per page in
--              div.col-md-12.novelbox; the mobile twin divs carry no novelbox
--              class, so they are not double-counted). Genre filter arrives as
--              ?main_genre=<id> (verified: numeric ids work, name strings do not).
--              The server clamps pages past the last one to the last page, so
--              hasNext is decided by li.page-item.active echoing the page we asked.
--   Search   : GET /proc/novel?cmd=novel_search&page=N&rows=30&search_type=all
--              &novel_type=2&search_val=<q> -> JSON { list[], total_cnt }.
--              novel_type=2 = 자유연재만 (free serialization only, the same
--              section as /freestory); without it the search also returns paid
--              plus-works.
--              Every HTML page carries <noscript><meta http-equiv="refresh"
--              content="0; url=/page/nojs"> — the engine follows meta refresh
--              like a 3xx and would hand back the generic "JavaScript disabled"
--              page, so HTML GETs pass followRedirects=false.
--   Book     : /novel/<no> — .epnew-novel-title, a.writer-name, .synopsis-story,
--              .writer-tag .tag, img.cover_img, 연재/완결 in the bare
--              div.ep-info-line (the writer block uses the same class with extra
--              classes, so the exact-class pattern picks the status line).
--   Chapters : /proc/episode_list (novel_no, sort=, page=0-based; GET and POST are
--              identical) -> table of tr.ep_style5 rows, 20 per page;
--              `const max_page = "N"` is the total page count; rows are
--              oldest-first (page 0 = EP.1..20). Pages are prefetched in
--              parallel batches on the first parsePage call.
--   Text     : POST /proc/viewer_data/<ep_no> -> JSON { s[] }. Without a
--              Referer header the endpoint answers 200 with an empty body, so the
--              viewer URL is passed explicitly. A PLUS (paid) episode answers the
--              same empty body without a login -> show_error with the login page.
--              The first segment is the cover block; hidden watermark
--              <p style='height: 0px;...'> blocks are dropped; &nbsp; becomes a space.
--   Login    : show_error's 3rd arg is the auth link the app opens;
--              https://novelpia.com/login is the site's login page.
--   CloudFront serves HTML only with a browser User-Agent -> Chrome Desktop preset.
--
-- BookMeta.extras keys with a visible effect in MiruTime: none used here.

id       = "novelpiafree"
name     = "NovelPia (Free)"
version  = "1.0.1"
baseUrl  = "https://novelpia.com"
language = "ko"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/novelpia.png"

-- getCatalogFiltered reads filters._query, so search+filter is one call.
search_filters = true

-- ── Helpers ──────────────────────────────────────────────────────────────────

-- Shared libs load lazily: a top-level require_lib would drop the plugin from
-- old builds, so the failure is a visible message on the first call instead.
local _libs
local function LIB(id)
    if not _libs then _libs = {} end
    if _libs[id] then return _libs[id] end
    local ok, lib = pcall(require_lib, id)
    if not ok or type(lib) ~= "table" then
        if type(show_error) == "function" then
            show_error("Requires NoveLA update", "This plugin needs the shared library '" .. id .. "'")
        end
        error("Requires NoveLA update (require_lib: " .. id .. ")", 0)
    end
    _libs[id] = lib
    return lib
end

-- Every HTML page carries <noscript><meta http-equiv="refresh" content="0; url=/page/nojs">.
-- The engine follows meta refresh like a 3xx, so the body would be the generic
-- "JavaScript disabled" page; followRedirects=false keeps the real page.
local function fetchPage(url)
    return LIB("fetch").page(url, { followRedirects = false })
end

local function absUrl(href)
    if type(href) ~= "string" or href == "" then return "" end
    return LIB("urls").absUrl(baseUrl, href)
end

-- One filter value. The tester passes select values as a one-element list while
-- the app passes a plain string, so both shapes are accepted.
local function scalar(filters, key)
    if type(filters) ~= "table" then return nil end
    local v = filters[key]
    if type(v) == "table" then v = v[1] end
    if type(v) ~= "string" or v == "" then return nil end
    return v
end

function getUserAgentPreset()
    return "Chrome Desktop"
end

-- ── Catalog / search / filtered search ───────────────────────────────────────

-- Main genre ids from the homepage menu (verified: every id answers 30 cards).
local GENRE_OPTIONS = {
    { value = "",  label = "전체 (All)" },
    { value = "1", label = "판타지 (Fantasy)" },
    { value = "2", label = "무협 (Martial Arts)" },
    { value = "3", label = "현대 (Modern)" },
    { value = "6", label = "로맨스 (Romance)" },
    { value = "12", label = "현대판타지 (Modern Fantasy)" },
    { value = "13", label = "라이트노벨 (Light Novel)" },
    { value = "14", label = "공포 (Horror)" },
    { value = "9", label = "SF (Sci-Fi)" },
    { value = "8", label = "스포츠 (Sports)" },
    { value = "7", label = "대체역사 (Alternate History)" },
    { value = "10", label = "기타 (Other)" },
}

local function catalogUrl(page, status, sort, genre)
    local url = baseUrl .. "/freestory/" .. status .. "/" .. sort .. "/" .. page .. "/all/"
    if genre ~= "" then url = url .. "?main_genre=" .. url_encode(genre) end
    return url
end

local function parseCatalog(body, page)
    local items = {}
    for _, card in ipairs(html_select(body, "div.novelbox")) do
        local titleEl = html_select_first(card.html, "b.name_st")
        if titleEl then
            -- The link lives in the onclick attribute, not in href.
            local no = (html_attr(card.html, "b.name_st", "onclick") or ""):match("/novel/(%d+)")
            if no then
                items[#items + 1] = {
                    title = string_clean(titleEl.text),
                    url   = baseUrl .. "/novel/" .. no,
                    cover = absUrl(html_attr(card.html, "img.cover_style", "src")),
                }
            end
        end
    end
    -- The server clamps pages past the last one and keeps the pager alive, so a
    -- plain rel=next check would loop: require the pager to echo our page.
    local active = html_select_first(body, "li.page-item.active")
    local seen = active and tonumber(string_clean(active.text))
    return { items = items, hasNext = #items > 0 and seen == page }
end

local function searchItems(query, page)
    -- novel_type=2 (자유연재만) keeps paid plus-works out; the catalog is
    -- /freestory, which is the same free section.
    local url = baseUrl .. "/proc/novel?cmd=novel_search&page=" .. page
        .. "&rows=30&search_type=all&novel_type=2&search_val=" .. url_encode(query)
    local r = http_get(url)
    if not r.success then return { items = {}, hasNext = false } end
    local data = json_parse(r.body)
    if type(data) ~= "table" or type(data.list) ~= "table" then
        return { items = {}, hasNext = false }
    end
    local items = {}
    for _, it in ipairs(data.list) do
        local no = it.novel_no
        local name = it.novel_name
        if no and type(name) == "string" and name ~= "" then
            local cover = (type(it.cover_url) == "string" and it.cover_url ~= "")
                and it.cover_url or it.novel_thumb_all
            items[#items + 1] = {
                title = string_clean(name),
                url   = baseUrl .. "/novel/" .. tostring(no),
                cover = absUrl(cover),
            }
        end
    end
    local total = tonumber(data.total_cnt) or 0
    return { items = items, hasNext = total > page * 30 }
end

function getCatalogList(index)
    return getCatalogFiltered(index, nil)
end

function getCatalogSearch(index, query)
    return getCatalogFiltered(index, { _query = { query or "" } })
end

function getCatalogFiltered(index, filters)
    local page = (index or 0) + 1
    local query = scalar(filters, "_query")
    if query then return searchItems(query, page) end

    local status = scalar(filters, "status") or "all"
    local sort   = scalar(filters, "sort") or "date"
    local genre  = scalar(filters, "genre") or ""
    local r = http_get(catalogUrl(page, status, sort, genre), { followRedirects = false })
    if not r.success then return { items = {}, hasNext = false } end
    return parseCatalog(r.body, page)
end

-- ── Book details ─────────────────────────────────────────────────────────────

function getBookTitle(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".epnew-novel-title")
    return el and string_clean(el.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local src = html_attr(body, "img.cover_img", "src")
    if not src or src == "" then return nil end
    return absUrl(src)
end

function getBookDescription(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".synopsis-story")
    return el and string_clean(el.text) or nil
end

function getBookAuthor(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "a.writer-name")
    return el and string_clean(el.text) or nil
end

function getBookGenres(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local names = {}
    for _, t in ipairs(html_select(body, "p.writer-tag span.tag")) do
        names[#names + 1] = (string_clean(t.text):gsub("^#", ""))
    end
    return LIB("meta").collectGenres(names)
end

function getBookStatus(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    -- Only the status line carries the bare class; writer/tag/count lines add
    -- extra classes, so the exact-class pattern separates them.
    local status = body:match('<div class="ep-info-line">%s*<span class="category-title">([^<]+)</span>')
    if not status then return nil end
    status = string_clean(status)
    if status == "연재" then return "Ongoing" end
    if status == "완결" then return "Completed" end
    return LIB("meta").status(status)
end

-- The book page carries no update date; the episode list does (YY.MM.DD on every
-- row). The last page holds the newest chapters, so its last row is the answer.
function getBookLastUpdate(bookUrl)
    local no = bookUrl and bookUrl:match("/novel/(%d+)")
    if not no then return nil end
    local r = http_get(episodeUrl(no, 0))
    if not r.success then return nil end
    local maxPage = tonumber(r.body:match('const max_page = "(%d+)"')) or 1
    local last = http_get(episodeUrl(no, maxPage - 1))
    if not last.success then return nil end
    local y, m, d
    for yy, mm, dd in last.body:gmatch("<b style='[^']*'>%s*(%d%d)%.(%d%d)%.(%d%d)%s*</b>") do
        y, m, d = yy, mm, dd
    end
    return y and ("20" .. y .. "-" .. m .. "-" .. d) or nil
end

-- ── Chapters ─────────────────────────────────────────────────────────────────

-- One episode-list page. GET answers byte-identically to POST (71821B on novel
-- 81527), so the parallel prefetch below can use http_get_batch, which is GET-only.
local function episodeUrl(no, sitePage)
    return baseUrl .. "/proc/episode_list?novel_no=" .. no .. "&sort=&page=" .. sitePage
end

-- The engine calls parsePage once per page, sequentially, so a per-page request
-- costs a full round trip times the page count (80 pages ≈ 75s one by one).
-- The first call therefore pulls every page up front in parallel batches, and
-- the following calls are served from memory (novelfull's pattern).
-- Pace measured on the live site with an 80-page novel: one page per call takes
-- ~75s; 20-wide batches with a 150ms gap take ~25s in the app. The server slows
-- every response as parallel width grows, so 32-wide is no faster, and 40-wide
-- with no gap never failed either (no 429 seen up to 40). 20 + 150ms keeps 2x
-- headroom under the widest burst that never failed.
-- http_get_batch is 4-wide unless maxConcurrent says otherwise, so the batch
-- size is passed explicitly or the "burst" is four requests at a time.
local BURST_CHUNK  = 20
local BURST_GAP_MS = 150

-- Parsed chapters, not raw bodies: a 350-page novel would otherwise pin ~25MB
-- of HTML for the whole chapter-list run.
local _bursts = {} -- bookUrl → { pages = { [sitePage] = chapters }, totalPages = N }

local function parseRows(body)
    local chapters = {}
    for _, row in ipairs(html_select(body, "tr.ep_style5")) do
        local titleEl = html_select_first(row.html, "b")
        -- data-episode-no lives on the <tr> itself, not in its innerHTML.
        local epNo = row:attr("data-episode-no")
        if titleEl and epNo then
            local name = string_clean(html_text(html_remove(titleEl.html, "span.b_free", "span.b_plus")))
            local epEl = html_select_first(row.html, "div.ep_style2 span")
            local title = name
            if epEl then title = string_clean(epEl.text) .. " " .. name end
            -- PLUS rows are paid episodes: the engine's Chapter has no flag,
            -- so the lock rides on the title (same convention as webnovel).
            if html_select_first(row.html, "span.b_plus") then title = title .. " 🔒" end
            chapters[#chapters + 1] = { title = title, url = baseUrl .. "/viewer/" .. epNo }
        end
    end
    return chapters
end

local function burstLoad(bookUrl, no, totalPages, firstBody)
    local pages = { [0] = parseRows(firstBody) }
    local first = 1
    while first < totalPages do
        local last = math.min(first + BURST_CHUNK - 1, totalPages - 1)
        local urls = {}
        for p = first, last do urls[#urls + 1] = episodeUrl(no, p) end
        local rs = http_get_batch(urls, { maxConcurrent = BURST_CHUNK })
        for i, res in ipairs(rs) do
            if res.success then pages[first + i - 1] = parseRows(res.body) end
        end
        if last < totalPages - 1 then sleep(BURST_GAP_MS) end
        first = last + 1
    end
    _bursts[bookUrl] = { pages = pages, totalPages = totalPages }
end

-- parsePage: the engine passes pages 1..N where 1 = oldest chapters; the site's
-- `page` parameter is 0-based, so site page = engine page - 1. Rows arrive
-- oldest-first (page 0 = EP.1..20), matching the engine order.
function parsePage(bookUrl, page)
    local no = bookUrl and bookUrl:match("/novel/(%d+)")
    if not no then return { chapters = {}, totalPages = 1 } end
    local sitePage = (page or 1) - 1

    -- Hot path: the first call prefetched every page.
    local burst = _bursts[bookUrl]
    if burst then
        local chapters = burst.pages[sitePage]
        if chapters then
            -- Missing pages (a failed batch item) fall through to the cold path.
            if sitePage == burst.totalPages - 1 then _bursts[bookUrl] = nil end
            return { chapters = chapters, totalPages = burst.totalPages }
        end
    end

    local r = http_get(episodeUrl(no, sitePage))
    if not r.success then return { chapters = {}, totalPages = 1 } end

    local totalPages = tonumber(r.body:match('const max_page = "(%d+)"')) or 1
    -- First call also learns the page count, so the rest is prefetched right away.
    if sitePage == 0 and totalPages > 1 then
        burstLoad(bookUrl, no, totalPages, r.body)
    end
    return { chapters = parseRows(r.body), totalPages = totalPages }
end

-- The viewer page HTML carries no text (it is loaded by XHR); the JSON endpoint
-- answers an empty body unless the Referer is the viewer URL, so it is set here.
-- A PLUS (paid) episode also answers an empty body without a login: that is the
-- one case worth a dialog, with the login page as the auth link.
local LOGIN_URL = "https://novelpia.com/login"

function getChapterText(html, url)
    local epNo = url and url:match("/viewer/(%d+)")
    if not epNo then return "" end
    local r = http_post(baseUrl .. "/proc/viewer_data/" .. epNo, "", {
        headers = { ["Referer"] = url },
    })
    if not r.success then return "" end
    local data = json_parse(r.body)
    if type(data) ~= "table" or type(data.s) ~= "table" or #data.s == 0 then
        if type(show_error) == "function" then
            show_error("PLUS episode", "This episode is paid (PLUS) or needs a novelpia.com account. Log in on the site, then retry.", LOGIN_URL)
        end
        return ""
    end

    local parts = {}
    for _, seg in ipairs(data.s) do
        local text = type(seg) == "table" and tostring(seg.text or "") or tostring(seg)
        if text:find("cover-wrapper", 1, true) then
            -- First segment: the cover block shown above the text.
            text = ""
        end
        text = text:gsub("&nbsp;", " ")
        -- Hidden watermark paragraphs (height: 0px) carry random junk.
        text = text:gsub("<p style='[^']*height: 0px[^']*'>[^<]*</p>", "")
        -- Inline markup leftovers (<b>, stray <p>) are formatting only.
        text = text:gsub("<[^>]*>", "")
        parts[#parts + 1] = text
    end
    return LIB("content").standardTransforms(table.concat(parts, ""), { domain = "novelpia.com" })
end

-- ── Filters ──────────────────────────────────────────────────────────────────

function getFilterList()
    return {
        {
            type         = "select",
            key          = "sort",
            label        = "Sort By",
            defaultValue = "date",
            options = {
                { value = "date", label = "Latest update" },
                { value = "view", label = "Most viewed" },
                { value = "vote", label = "Most recommended" },
            },
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "all",
            options = {
                { value = "all",      label = "All works" },
                { value = "new",      label = "New works" },
                { value = "complete", label = "Completed" },
            },
        },
        {
            type         = "select",
            key          = "genre",
            label        = "Genre",
            defaultValue = "",
            options      = GENRE_OPTIONS,
        },
    }
end