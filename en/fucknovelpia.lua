-- ── Metadata ─────────────────────────────────────────────────────────────────
-- FuckNovelpia (fucknovelpia.com) — English translations of Korean/Chinese/Japanese
-- web novels. Server-rendered PHP, no JSON API.
--   Catalog  : /search.php?sort=<sort>  (24 cards, <li class="book card-book">)
--              pager: "Page X of Y" in .pager__status; the server clamps pages past
--              1000 to page 1000, so X (not Y) decides hasNext.
--   Search   : the same page with &q=<query> (without sort the site ranks
--              by relevance).
--   Filters  : sort / quality / country / status / genres_include[] / genres_exclude[]
--              / genre_mode / tags_include[] / tags_exclude[] / tag_mode / feed /
--              chapters_min / chapters_max / year_from / year_to / letter / author /
--              uploader / translator_group / read_only / has_images  (all read from
--              the advanced-search form and verified against live responses).
--   Updates  : /updates.php?type=updates|new-novel&quality=...&country=...&page=N
--              (release feed, 100 rows per site page, handed out 20 per call).
--   Book     : /novel/<slug> — one <script type="application/ld+json"> Book block
--              (name, description, author, genre, numberOfPages, datePublished,
--              creativeWorkStatus, aggregateRating, alternateName, translationOfWork)
--              plus DOM facts: .novel-hero__cover img (+ its onerror fallback — the
--              CDN holds exactly one of cover.webp/cover.jpg per book), .flag-pill
--              (KR/CN/JP), time.novel-upd-bar__dt, .low-tag.
--   Chapters : /chapter.php?hash=<hash>&ch=NNNN — the list lives in
--              #chapter-list, oldest first. Long books carry only the first
--              rows inline (data-ssr-partial); the rest comes from
--              /v2/api_chapter_list.php?hash=<hash>[&v=<version>].
--              .ch-img-pill marks illustration chapters and appends 🖼 to the title.
--   Text     : #reader (<p> paragraphs, inline <img> illustrations are kept by
--              html_text as <img src="..."/>).
--   Cloudflare: catalog/book/search answer 200; chapter.php answers a JS challenge,
--              so the engine's built-in CF bypass is required (no cf_options).
--
-- BookMeta.extras keys with a visible effect in MiruTime:
--   altTitle -> subtitle under the title; tags -> chips next to the genres
--   (country flag + "Low quality"); language -> origin-language tag (EPUB naming).
-- Other keys are stored but no screen renders them.

id       = "fucknovelpia"
name     = "FuckNovelpia"
version  = "1.0.2"
baseUrl  = "https://fucknovelpia.com"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/fucknovelpia.png"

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

local function fetchPage(url)
    return LIB("fetch").page(url)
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

-- Array filter value (genres_included / tags_included / ...).
local function list(filters, key)
    if type(filters) ~= "table" then return {} end
    local v = filters[key]
    if type(v) ~= "table" then return {} end
    return v
end

-- Keep only digits from a filter value ("1,200" -> "1200").
local function digits(v)
    if type(v) == "table" then v = v[1] end
    if v == nil then return "" end
    return (string.gsub(tostring(v), "%D", ""))
end

-- Origin country comes from the flag pill (KR / CN / JP); the same code gives
-- the origin language for the EPUB tag.
local COUNTRY = {
    KR = { flag = "🇰🇷", name = "Korea",  lang = "Korean"  },
    CN = { flag = "🇨🇳", name = "China",  lang = "Chinese" },
    JP = { flag = "🇯🇵", name = "Japan",  lang = "Japanese" },
}

local function countryFlag(text)
    local country = COUNTRY[string_clean(text or ""):upper()]
    return country and country.flag or ""
end

-- ── Catalog / search / filtered search ───────────────────────────────────────

-- "Page 1000 of 1,345" -> requested_page_matches, total_pages.
local function pageInfo(body)
    local el = html_select_first(body, ".pager__status")
    if not el then return nil end
    local x, y = string_clean(el.text):match("Page%s+([%d,]+)%s+of%s+([%d,]+)")
    if not x then return nil end
    return tonumber((x:gsub(",", ""))), tonumber((y:gsub(",", "")))
end

-- "142 ch · IMG · smut" -> chapters 142, hasImages true. Either part is optional.
local function subFacts(el)
    local chapters, hasImages = nil, false
    if not el then return chapters, hasImages end
    local s = string_clean(el.text or "")
    local pos = 1
    while true do
        local i = string.find(s, "·", pos, true)
        local token = string_trim(i and s:sub(pos, i - 1) or s:sub(pos))
        if token == "IMG" then
            hasImages = true
        else
            local num = token:match("^([%d,]+)%s*ch$")
            if num then
                local n = tonumber((num:gsub(",", "")))
                if n then chapters = n end
            end
        end
        if not i then break end
        pos = i + #"·"
    end
    return chapters, hasImages
end

local function fetchItems(url, page)
    local body = fetchPage(url)
    if not body then return { items = {}, hasNext = false } end

    local items = {}
    for _, card in ipairs(html_select(body, "li.card-book")) do
        local a = html_select_first(card.html, "a[href]")
        local titleEl = html_select_first(card.html, "h3.book__title")
        if a and titleEl then
            local item = {
                title = string_clean(titleEl.text),
                url   = absUrl(a.href),
                cover = absUrl(html_attr(card.html, "img", "src")),
            }

            -- One badge slot: rank "#N", a status ("END", "HIATUS"), or the
            -- low-quality warning.
            local badge = html_select_first(card.html, ".book__badge")
            local rankStatus, lowQuality = "", false
            if badge then
                local cls = badge:attr("class") or ""
                local title = badge:attr("title") or ""
                if string.find(cls, "book__badge--warn", 1, true)
                    or string.find(string.lower(title), "low-quality", 1, true) then
                    lowQuality = true
                else
                    rankStatus = string_clean(badge.text or "")
                end
            end

            local flagEl = html_select_first(card.html, ".book__flag span")
            local flag = countryFlag(flagEl and flagEl.text or "")

            local top = {}
            if rankStatus ~= "" then top[#top + 1] = rankStatus end
            if flag ~= "" then top[#top + 1] = flag end
            if #top > 0 then item.topRightBadge = table.concat(top, " · ") end

            local chapters, hasImages = subFacts(html_select_first(card.html, "p.book__sub"))
            local left = {}
            if chapters then left[#left + 1] = tostring(chapters) .. " ch" end
            if hasImages then left[#left + 1] = "🖼" end
            if #left > 0 then item.bottomLeftBadge = table.concat(left, " · ") end

            if lowQuality then item.bottomRightBadge = "⚠ Low quality" end

            items[#items + 1] = item
        end
    end

    -- The server clamps page>1000 to page 1000 and keeps offering "next", so a
    -- plain rel=next check would loop forever: require the pager to echo the
    -- page we asked for.
    local seen, total = pageInfo(body)
    local hasNext = #items > 0 and seen ~= nil and seen == page and total > seen
    return { items = items, hasNext = hasNext }
end

-- ── Release feed (/updates.php) ──────────────────────────────────────────────

local function nowMs()
    if os_time then
        local ok, v = pcall(os_time)
        if ok and type(v) == "number" then return v end
    end
    return os.time() * 1000
end

-- Catalog requests fail quietly: the app shows its own error/CF UI.
local function quietFetch(url)
    local r = http_get(url)
    if r and r.success and r.body and r.body ~= "" then return r.body end
    if type(log_error) == "function" then
        log_error("fucknovelpia: request failed for " .. tostring(url))
    end
    return nil
end

local function parseUpdateRows(body)
    local items = {}
    for _, row in ipairs(html_select(body, "tr.rt-item-row")) do
        local a = html_select_first(row.html, "a.rt-series__link")
        local href = a and a.href or ""
        if string.find(href, "/novel/", 1, true) then
            local t = html_select_first(row.html, ".rt-title")
            local title = t and string_clean(t.text) or ""
            if title ~= "" then
                local item = {
                    title = title,
                    url   = absUrl(href),
                    cover = absUrl(html_attr(row.html, "img", "src")),
                }
                -- row.html is an HTML fragment, so the td.rt-origin wrapper is gone.
                local flagEl = html_select_first(row.html, ".flag-pill span")
                local flag = countryFlag(flagEl and flagEl.text or "")
                if flag ~= "" then item.topRightBadge = flag end
                items[#items + 1] = item
            end
        end
    end
    return items
end

local function updateHasNext(body)
    if #html_select(body, "a[rel=next]") > 0 then return true end
    local seen, total = pageInfo(body)
    return seen ~= nil and total > seen
end

-- The feed is long (100 rows per site page), so it is handed out in chunks:
-- each call returns 20 novels and reads more site pages only when needed.
local UPDATES_CHUNK     = 20
local UPDATES_MAX_FETCH = 5
local UPDATES_BUDGET_MS = 30 * 1000
local _updates = nil

local function loadUpdates(feedType, quality, country, index)
    index = tonumber(index) or 0
    if feedType ~= "updates" and feedType ~= "new-novel" then feedType = "all" end
    quality = string.lower(tostring(quality or ""))
    if quality ~= "standard" and quality ~= "low" then quality = "all" end
    country = string.lower(tostring(country or ""))
    if country ~= "korea" and country ~= "china" and country ~= "japan" then country = "" end
    local key = feedType .. "|" .. quality .. "|" .. country

    if index == 0 or not _updates or _updates.key ~= key then
        _updates = { key = key, items = {}, seen = {}, nextPage = 1, done = false }
    end
    local feed = _updates

    local need = (index + 1) * UPDATES_CHUNK
    local startedAt, fetches, failed = nowMs(), 0, false

    while #feed.items < need and not feed.done do
        if fetches >= UPDATES_MAX_FETCH or (fetches > 0 and (nowMs() - startedAt) >= UPDATES_BUDGET_MS) then
            break
        end
        fetches = fetches + 1

        local parts = {}
        if feedType ~= "all" then parts[#parts + 1] = "type=" .. url_encode(feedType) end
        if quality ~= "all" then parts[#parts + 1] = "quality=" .. url_encode(quality) end
        if country ~= "" then parts[#parts + 1] = "country=" .. url_encode(country) end
        if feed.nextPage > 1 then parts[#parts + 1] = "page=" .. feed.nextPage end
        local url = baseUrl .. "/updates.php"
        if #parts > 0 then url = url .. "?" .. table.concat(parts, "&") end

        local body = quietFetch(url)
        if not body then
            failed = true
            break
        end

        local rows = parseUpdateRows(body)
        for _, row in ipairs(rows) do
            if not feed.seen[row.url] then
                feed.seen[row.url] = true
                feed.items[#feed.items + 1] = row
            end
        end
        feed.nextPage = feed.nextPage + 1
        if #rows == 0 or not updateHasNext(body) then feed.done = true end
    end

    -- A failed request serves nothing for this chunk; cached rows stay so the
    -- next call continues from the page that failed.
    if failed then return { items = {}, hasNext = false } end

    local items = {}
    for i = index * UPDATES_CHUNK + 1, math.min(#feed.items, need) do
        items[#items + 1] = feed.items[i]
    end
    return { items = items, hasNext = (#feed.items > need) or (not feed.done) }
end

local function buildUrl(index, filters)
    local page = (index or 0) + 1
    local parts = {
        "sort=" .. url_encode(scalar(filters, "sort") or "popular"),
        "page=" .. page,
    }
    local function add(key, value)
        if value == nil or value == "" then return end
        parts[#parts + 1] = url_encode(key) .. "=" .. url_encode(value)
    end

    add("q", scalar(filters, "_query"))
    for _, key in ipairs({
        "quality", "country", "status", "genre_mode", "tag_mode", "letter",
        "author", "uploader", "translator_group", "read_only",
    }) do
        add(key, scalar(filters, key))
    end
    for _, key in ipairs({ "chapters_min", "chapters_max", "year_from", "year_to" }) do
        add(key, digits(filters and filters[key]))
    end
    for _, v in ipairs(list(filters, "genres_included")) do add("genres_include[]", v) end
    for _, v in ipairs(list(filters, "genres_excluded")) do add("genres_exclude[]", v) end
    for _, v in ipairs(list(filters, "tags_included")) do add("tags_include[]", v) end
    local excluded, seenExcluded = {}, {}
    local function addExcluded(v)
        if v == nil or v == "" then return end
        local s = tostring(v)
        if not seenExcluded[s] then
            seenExcluded[s] = true
            excluded[#excluded + 1] = s
        end
    end
    for _, v in ipairs(list(filters, "tags_excluded")) do addExcluded(v) end
    for _, v in ipairs(list(filters, "exclude_tags_included")) do addExcluded(v) end
    for _, v in ipairs(excluded) do add("tags_exclude[]", v) end
    if scalar(filters, "has_images") == "true" then add("has_images", "1") end

    return baseUrl .. "/search.php?" .. table.concat(parts, "&"), page
end

function getCatalogList(index)
    local url, page = buildUrl(index, nil)
    return fetchItems(url, page)
end

function getCatalogSearch(index, query)
    return getCatalogFiltered(index, { _query = { query or "" } })
end

function getCatalogFiltered(index, filters)
    index = tonumber(index) or 0
    filters = filters or {}
    local query = scalar(filters, "_query") or ""
    local sort = scalar(filters, "sort") or ""

    if sort == "" then
        sort = query ~= "" and "relevance" or "popular"
    elseif sort == "relevance" and query == "" then
        sort = "popular"
    elseif sort == "updates" and query ~= "" then
        -- The release feed has no search box; keep the search on search.php.
        sort = "relevance"
    end

    if sort == "updates" then
        return loadUpdates(
            scalar(filters, "feed") or "all",
            scalar(filters, "quality") or "all",
            scalar(filters, "country") or "",
            index
        )
    end

    local effective = {}
    for k, v in pairs(filters) do effective[k] = v end
    effective.sort = sort
    local url, page = buildUrl(index, effective)
    return fetchItems(url, page)
end

-- ── Book details ─────────────────────────────────────────────────────────────

-- The page carries exactly one Book JSON-LD block; scan defensively in case an
-- ad or widget adds another ld+json block.
local function ldBook(body)
    if not body then return nil end
    local pos = 1
    while true do
        local marker = body:find("application/ld+json", pos, true)
        if not marker then return nil end
        local start = body:find(">", marker, true)
        local stop = start and body:find("</script>", start, true)
        if not stop then return nil end
        local ok, parsed = pcall(json_parse, body:sub(start + 1, stop - 1))
        if ok and type(parsed) == "table" and parsed["@type"] == "Book" then
            return parsed
        end
        pos = stop
    end
end

local function bookPage(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil, nil end
    return ldBook(body), body
end

function getBookTitle(bookUrl)
    local j, body = bookPage(bookUrl)
    if type(j) == "table" and type(j.name) == "string" and j.name ~= "" then
        return string_trim(j.name)
    end
    local el = body and html_select_first(body, "h1.novel-title")
    return el and string_clean(el.text) or nil
end

-- Cover: the hero <img> always lists cover.webp in src, and its onerror carries
-- the file that actually exists: for jpg-only books it is /covers/<hash>/cover.jpg,
-- for webp books it is a site-asset placeholder (ignored here). Both cases were
-- checked against the CDN (webp 404 / jpg 404 are mutually exclusive per book),
-- so the declared fallback is used instead of guessing extensions.
local function heroCover(body)
    local src = html_attr(body, ".novel-hero__cover img", "src")
    if not src or src == "" then return "" end
    local onerror = html_attr(body, ".novel-hero__cover img", "onerror")
    local fallback = onerror and onerror:match("(https?://[^'\"]+/cover%.[a-z]+)")
    return absUrl(fallback or src)
end

function getBookCoverImageUrl(bookUrl)
    local _, body = bookPage(bookUrl)
    if not body then return nil end
    local cover = heroCover(body)
    return cover ~= "" and cover or nil
end

function getBookDescription(bookUrl)
    local j, body = bookPage(bookUrl)
    if type(j) == "table" and type(j.description) == "string" and j.description ~= "" then
        return string_trim(j.description)
    end
    local el = body and html_select_first(body, "p[data-desc-box]")
    return el and string_trim(el.text) or nil
end

function getBookAuthor(bookUrl)
    local j = bookPage(bookUrl)
    local author = type(j) == "table" and j.author
    if type(author) == "table" and type(author.name) == "string" and author.name ~= "" then
        return string_trim(author.name)
    end
    return nil
end

function getBookGenres(bookUrl)
    local j = bookPage(bookUrl)
    local genres = type(j) == "table" and j.genre
    if type(genres) ~= "table" then return {} end

    local out = {}
    for _, g in ipairs(genres) do
        if type(g) == "string" and g ~= "" then out[#out + 1] = string_trim(g) end
    end
    return out
end

function getBookStatus(bookUrl)
    local j, body = bookPage(bookUrl)
    if type(j) == "table" and type(j.creativeWorkStatus) == "string" and j.creativeWorkStatus ~= "" then
        return string_trim(j.creativeWorkStatus)
    end
    local el = body and html_select_first(body, ".status-badge")
    return el and string_clean(el.text) or nil
end

function getBookRating(bookUrl)
    local j, body = bookPage(bookUrl)
    local rating = type(j) == "table" and j.aggregateRating
    local value = type(rating) == "table" and rating.ratingValue
    if type(value) == "string" or type(value) == "number" then
        -- The site rates out of 5; the engine rescales only when the scale is given.
        return tostring(value) .. "/5"
    end
    -- Some books omit aggregateRating from JSON-LD while the page still shows
    -- the score: <li>★ <strong>4.8</strong> <span class="muted">(4)</span></li>.
    if not body then return nil end
    for _, li in ipairs(html_select(body, ".novel-meta-line li")) do
        if string.find(li.text or "", "★", 1, true) then
            local strong = html_select_first(li.html, "strong")
            local n = strong and tonumber(string_clean(strong.text or ""))
            if n then return tostring(n) .. "/5" end
        end
    end
    return nil
end

function getBookLastUpdate(bookUrl)
    local _, body = bookPage(bookUrl)
    local dt = body and html_attr(body, "time.novel-upd-bar__dt", "datetime")
    if not dt or dt == "" then return nil end
    return LIB("meta").normalizeDate(dt)
end

function getBookExtras(bookUrl)
    local j, body = bookPage(bookUrl)
    if not body then return {} end

    local extras = {}

    local alt = type(j) == "table" and j.alternateName
    if type(alt) == "table" then
        for _, name in ipairs(alt) do
            if type(name) == "string" and name ~= "" then
                extras["altTitle"] = string_trim(name)
                break
            end
        end
    end

    local codeEl = html_select_first(body, ".novel-meta-line .flag-pill span")
    local country = codeEl and COUNTRY[string_clean(codeEl.text):upper()]
    local chips = {}
    if country then
        chips[#chips + 1] = country.flag .. " " .. country.name
        extras["language"] = country.lang
    end
    if html_select_first(body, ".low-tag") then chips[#chips + 1] = "Low quality" end
    if #chips > 0 then extras["tags"] = table.concat(chips, ", ") end

    return extras
end

-- ── Chapters ─────────────────────────────────────────────────────────────────

-- Long books carry only the first rows inline and the list address returns the
-- rest: {"chapters":[{"n":1,"key":"0001","label":"Chapter 1","img":1}, ...]}.
local LIST_API = "/v2/api_chapter_list.php"

local function failReason(r)
    if type(r) ~= "table" then return "no response" end
    if r.success then return "the site returned an empty page" end
    local code = tonumber(r.code)
    if code and code > 0 then
        if code == 429 then return "HTTP 429: too many requests" end
        return "HTTP " .. string.format("%d", code)
    end
    local netReasons = {
        Timeout = "timed out",
        DnsFailure = "server not found",
        ResponseTooLarge = "response too large",
        Network = "network error",
    }
    return netReasons[r.errorType] or tostring(r.errorType or "network error")
end

-- Number kept in a text or attribute ("12,553" -> 12553); nil when not numeric.
local function toCount(text)
    return tonumber((string.gsub(text or "", "[%s,]", "")))
end

-- Number or text from the JSON as text (7 -> "7", "0001" -> "0001").
local function asText(v)
    if type(v) == "number" then
        if v == math.floor(v) then return string.format("%d", v) end
        return tostring(v)
    end
    if type(v) == "string" then return v end
    return ""
end

local function oldestFirst(rows)
    local n = #rows
    if n > 1 and rows[1].num and rows[n].num and rows[1].num > rows[n].num then
        local reversed = {}
        for i = n, 1, -1 do reversed[#reversed + 1] = rows[i] end
        rows = reversed
    end
    return rows
end

-- Chapter rows carried by the page itself, oldest first.
local function chapterRows(src)
    local rows = {}
    for _, li in ipairs(html_select(src, "#chapter-list li")) do
        local a = html_select_first(li.html, "a[href]")
        if a and a.href and a.href ~= "" then
            local url = absUrl(a.href)
            if url ~= "" then
                local num = tonumber(li:attr("data-ch"))
                local label = html_select_first(a.html, "span.ch-list__lbl")
                local title = label and string_clean(label.text) or string_clean(a.text)
                if title == "" then title = "Chapter " .. (num and asText(num) or "") end
                -- The IMG pill marks chapters that carry illustrations.
                if html_select_first(a.html, ".ch-img-pill") then title = title .. " 🖼" end
                rows[#rows + 1] = { title = title, url = url, num = num }
            end
        end
    end
    return oldestFirst(rows)
end

-- What the book page says about its chapter list (rows, hash, version, total,
-- whether the list is partial, last update time).
local function readList(body)
    local main = html_select_first(body, "main[data-novel-hash]")
    local pageHtml = main and main.html or body
    local function mainAttr(name)
        if not main then return "" end
        local v = main:attr(name)
        return v and string_trim(v) or ""
    end

    local rows = chapterRows(pageHtml)
    local chapters = {}
    for _, row in ipairs(rows) do
        chapters[#chapters + 1] = { title = row.title, url = row.url }
    end

    local hash = mainAttr("data-novel-hash")
    if hash == "" and chapters[1] then
        hash = string.match(chapters[1].url, "[?&]hash=([^&#]+)") or ""
    end
    local version = mainAttr("data-novel-version")
    if version == "" then version = "main" end

    local flag = string.lower(string_trim(html_attr(pageHtml, "#chapter-list", "data-ssr-partial") or ""))
    local flagged = (flag == "1" or flag == "true")
    local declared = toCount(html_attr(pageHtml, "#chapter-list", "data-ssr-total"))
    if not declared or declared <= 0 then
        declared = toCount(mainAttr("data-novel-total")) or 0
    end

    local updated = html_attr(body, "time.novel-upd-bar__dt", "datetime")
    if updated == "" then updated = html_attr(body, ".novel-upd-bar__dt", "datetime") end
    if updated == "" then updated = html_attr(body, "time[datetime]", "datetime") end

    return {
        chapters = chapters,
        hash = hash,
        version = version,
        total = math.max(declared, #chapters),
        flagged = flagged,
        partial = flagged or declared > #chapters,
        updated = string_trim(updated),
    }
end

-- Chapters from the list API answer, using the same plain chapter URLs.
local function apiEntries(data, info)
    local items = type(data) == "table" and data.chapters or nil
    if type(items) ~= "table" then return nil end

    local head = baseUrl .. "/chapter.php?hash=" .. url_encode(info.hash) .. "&ch="
    local tail = info.version ~= "main" and ("&v=" .. url_encode(info.version)) or ""

    local rows, seen = {}, {}
    for i = 1, #items do
        local it = items[i]
        local key, num, label, img = "", nil, "", nil
        if type(it) == "table" then
            key = string_trim(asText(it.key))
            num = tonumber(it.n)
            label = string_trim((string.gsub(asText(it.label), "%s+", " ")))
            img = it.img
        end
        if key ~= "" then
            local url = head .. url_encode(key) .. tail
            if not seen[url] then
                seen[url] = true
                local shown = (num and num >= 0) and asText(num) or (string.gsub(key, "^0+", ""))
                if shown == "" then shown = "0" end
                if label == "" then label = "Chapter " .. shown end
                if img == true or img == 1 or img == "1" then label = label .. " 🖼" end
                rows[#rows + 1] = { title = label, url = url, num = num }
            end
        end
    end
    rows = oldestFirst(rows)

    local chapters = {}
    for _, row in ipairs(rows) do
        chapters[#chapters + 1] = { title = row.title, url = row.url }
    end
    return chapters
end

-- Full chapter list from the list API; returns chapters or nil and an English reason.
local function loadFullList(bookUrl, info)
    if info.hash == "" then return nil, "the page does not identify the book" end

    local url = baseUrl .. LIST_API .. "?hash=" .. url_encode(info.hash)
    if info.version ~= "main" then url = url .. "&v=" .. url_encode(info.version) end
    local config = {
        headers = {
            Accept = "application/json, text/plain, */*",
            Referer = bookUrl,
        },
    }

    local r = http_get(url, config)
    -- One retry on a server error or a dropped connection.
    if r and not r.success then
        local code = tonumber(r.code) or 0
        if (code >= 500 and code <= 599) or r.errorType == "Network" then
            if type(sleep) == "function" then sleep(1500) end
            r = http_get(url, config)
        end
    end
    if not (r and r.success and r.body and r.body ~= "") then
        return nil, failReason(r)
    end

    local ok, data = pcall(json_parse, r.body)
    if not ok or type(data) ~= "table" then
        return nil, "the site did not answer with a chapter list"
    end
    local chapters = apiEntries(data, info)
    if not chapters or #chapters == 0 then
        return nil, "the chapter list came back empty"
    end
    return chapters
end

-- Direct http_get on purpose: a cached page would hide new chapters.
function getChapterList(bookUrl)
    local r = http_get(bookUrl)
    if not r or not r.success or not r.body or r.body == "" then
        log_error("fucknovelpia: could not load the book page for chapters: " .. tostring(bookUrl))
        if type(show_error) == "function" then
            show_error("FuckNovelpia", "Could not load the book page (" .. failReason(r) .. ").", bookUrl)
        end
        return nil
    end
    local body = r.body
    local info = readList(body)
    local chapters = info.chapters

    if info.partial then
        local full, why = loadFullList(bookUrl, info)
        if full and #full > 0 and #full >= #chapters then
            chapters = full
        elseif info.flagged or #chapters == 0 then
            -- Never return a short list here: the app would store the book as
            -- if it had no more chapters.
            log_error("fucknovelpia: partial chapter list (" .. #chapters .. " of " .. info.total
                .. ") and the full list failed for " .. tostring(bookUrl)
                .. (why and (" (" .. why .. ")") or ""))
            if type(show_error) == "function" then
                show_error("FuckNovelpia",
                    "The book page shows only part of its chapter list and the full list could not be loaded ("
                    .. (why or "unknown reason") .. "). Try again later.", bookUrl)
            end
            return nil
        end
    end

    if #chapters == 0 then
        log_error("fucknovelpia: 0 chapters in " .. tostring(bookUrl))
        if type(show_error) == "function" then
            show_error("FuckNovelpia", "The book page did not contain a chapter list. Open it in the app browser to see what the site shows.", bookUrl)
        end
        return nil
    end
    return chapters
end

-- Direct http_get on purpose: a cached page would hide chapter updates.
function getChapterListHash(bookUrl)
    local r = http_get(bookUrl)
    if not r or not r.success or not r.body or r.body == "" then return nil end
    local info = readList(r.body)
    if info.partial then
        -- The first rows of a partial list do not change when chapters are
        -- added; the declared total and the last update time do.
        if info.total <= 0 then return nil end
        return string.format("%d", math.floor(info.total)) .. ":" .. info.updated .. ":partial"
    end
    local chapters = info.chapters
    if #chapters == 0 then return nil end
    return #chapters .. ":" .. chapters[#chapters].url
end

function getChapterText(html, url)
    if not html or html == "" then return "" end
    local el = html_select_first(html, "#reader")
    if not el then return "" end
    -- The first <h1> is "Chapter N: <title>"; standardTransforms drops it as a
    -- duplicate of the chapter title the reader already shows.
    local text = html_text(html_remove(el.html, "script", "style"))
    return LIB("content").standardTransforms(text, { lang = "en", domain = "fucknovelpia.com" })
end

-- ── Filters ──────────────────────────────────────────────────────────────────

local GENRE_OPTIONS = {
    { value = "4",  label = "Fantasy" },
    { value = "7",  label = "Romance" },
    { value = "2",  label = "Action" },
    { value = "3",  label = "Adventure" },
    { value = "12", label = "Harem" },
    { value = "1",  label = "Academy" },
    { value = "15", label = "Slice of Life" },
    { value = "9",  label = "Martial Arts" },
    { value = "8",  label = "School" },
    { value = "6",  label = "Mystery" },
    { value = "14", label = "Sci-Fi" },
    { value = "13", label = "Historical" },
    { value = "5",  label = "Horror" },
    { value = "10", label = "Smut" },
    { value = "11", label = "Adult" },
    { value = "16", label = "Sports" },
}

local TAG_OPTIONS = {
    { value = "academy setting", label = "Academy setting" },
    { value = "adventurer guild", label = "Adventurer guild" },
    { value = "age gap", label = "Age gap" },
    { value = "ai", label = "AI" },
    { value = "alchemy", label = "Alchemy" },
    { value = "aliens", label = "Aliens" },
    { value = "alternate history", label = "Alternate history" },
    { value = "androids", label = "Androids" },
    { value = "angels", label = "Angels" },
    { value = "anti-hero", label = "Anti-hero" },
    { value = "apocalypse system", label = "Apocalypse system" },
    { value = "army building", label = "Army building" },
    { value = "arranged marriage", label = "Arranged marriage" },
    { value = "artifact user", label = "Artifact user" },
    { value = "assassin", label = "Assassin" },
    { value = "awakening", label = "Awakening" },
    { value = "bad girl", label = "Bad girl" },
    { value = "battle heavy", label = "Battle heavy" },
    { value = "beast taming", label = "Beast taming" },
    { value = "beastfolk", label = "Beastfolk" },
    { value = "berserker", label = "Berserker" },
    { value = "betrayal", label = "Betrayal" },
    { value = "bisexual protagonist", label = "Bisexual protagonist" },
    { value = "blackmail", label = "Blackmail" },
    { value = "blood magic", label = "Blood magic" },
    { value = "body horror", label = "Body horror" },
    { value = "brainwashing", label = "Brainwashing" },
    { value = "breakup", label = "Breakup" },
    { value = "broken protagonist", label = "Broken protagonist" },
    { value = "bureaucracy", label = "Bureaucracy" },
    { value = "cat girl", label = "Cat girl" },
    { value = "cheat ability", label = "Cheat ability" },
    { value = "childhood friends", label = "Childhood friends" },
    { value = "chosen one", label = "Chosen one" },
    { value = "church", label = "Church" },
    { value = "city building", label = "City building" },
    { value = "class system", label = "Class system" },
    { value = "cold protagonist", label = "Cold protagonist" },
    { value = "comedy", label = "Comedy" },
    { value = "conspiracy", label = "Conspiracy" },
    { value = "contract marriage", label = "Contract marriage" },
    { value = "cooking", label = "Cooking" },
    { value = "corporate war", label = "Corporate war" },
    { value = "corruption", label = "Corruption" },
    { value = "courtroom", label = "Courtroom" },
    { value = "crafting", label = "Crafting" },
    { value = "crime", label = "Crime" },
    { value = "criminal organization", label = "Criminal organization" },
    { value = "cult", label = "Cult" },
    { value = "cultivation", label = "Cultivation" },
    { value = "cursed power", label = "Cursed power" },
    { value = "cyberpunk", label = "Cyberpunk" },
    { value = "daily life", label = "Daily life" },
    { value = "dark fantasy", label = "Dark fantasy" },
    { value = "dark magic", label = "Dark magic" },
    { value = "demon lord", label = "Demon lord" },
    { value = "demon powers", label = "Demon powers" },
    { value = "demon protagonist", label = "Demon protagonist" },
    { value = "demons", label = "Demons" },
    { value = "depression", label = "Depression" },
    { value = "detective", label = "Detective" },
    { value = "detective setting", label = "Detective setting" },
    { value = "diplomacy", label = "Diplomacy" },
    { value = "divine powers", label = "Divine powers" },
    { value = "domestic life", label = "Domestic life" },
    { value = "dragon protagonist", label = "Dragon protagonist" },
    { value = "dragonkin", label = "Dragonkin" },
    { value = "dungeon", label = "Dungeon" },
    { value = "dungeon world", label = "Dungeon world" },
    { value = "dwarves", label = "Dwarves" },
    { value = "dystopia", label = "Dystopia" },
    { value = "economy", label = "Economy" },
    { value = "elemental magic", label = "Elemental magic" },
    { value = "elves", label = "Elves" },
    { value = "empire building", label = "Empire building" },
    { value = "enemies to lovers", label = "Enemies to lovers" },
    { value = "erotic", label = "Erotic" },
    { value = "experiments", label = "Experiments" },
    { value = "explicit sex", label = "Explicit sex" },
    { value = "fake dating", label = "Fake dating" },
    { value = "family drama", label = "Family drama" },
    { value = "farming", label = "Farming" },
    { value = "female protagonist", label = "Female protagonist" },
    { value = "forbidden love", label = "Forbidden love" },
    { value = "forbidden magic", label = "Forbidden magic" },
    { value = "forensics", label = "Forensics" },
    { value = "found family", label = "Found family" },
    { value = "fox girl", label = "Fox girl" },
    { value = "friends to lovers", label = "Friends to lovers" },
    { value = "futanari", label = "Futanari" },
    { value = "game world", label = "Game world" },
    { value = "game-like world", label = "Game-like world" },
    { value = "gangs", label = "Gangs" },
    { value = "gaslighting", label = "Gaslighting" },
    { value = "gender bender", label = "Gender bender" },
    { value = "genetic engineering", label = "Genetic engineering" },
    { value = "genius protagonist", label = "Genius protagonist" },
    { value = "girl", label = "Girl" },
    { value = "goblins", label = "Goblins" },
    { value = "gods", label = "Gods" },
    { value = "gore", label = "Gore" },
    { value = "grief", label = "Grief" },
    { value = "hacking", label = "Hacking" },
    { value = "harem", label = "Harem" },
    { value = "healer", label = "Healer" },
    { value = "healing story", label = "Healing story" },
    { value = "heist", label = "Heist" },
    { value = "hero", label = "Hero" },
    { value = "historical setting", label = "Historical setting" },
    { value = "holy magic", label = "Holy magic" },
    { value = "horror elements", label = "Horror elements" },
    { value = "hypnosis", label = "Hypnosis" },
    { value = "imperial court", label = "Imperial court" },
    { value = "investigation", label = "Investigation" },
    { value = "isekai", label = "Isekai" },
    { value = "kemonomimi", label = "Kemonomimi" },
    { value = "kidnapping", label = "Kidnapping" },
    { value = "kind protagonist", label = "Kind protagonist" },
    { value = "kingdom building", label = "Kingdom building" },
    { value = "kingdom setting", label = "Kingdom setting" },
    { value = "leadership", label = "Leadership" },
    { value = "leveling", label = "Leveling" },
    { value = "litrpg", label = "Litrpg" },
    { value = "love triangle", label = "Love triangle" },
    { value = "madness", label = "Madness" },
    { value = "mafia", label = "Mafia" },
    { value = "mage protagonist", label = "Mage protagonist" },
    { value = "magic", label = "Magic" },
    { value = "male protagonist", label = "Male protagonist" },
    { value = "management", label = "Management" },
    { value = "manipulation", label = "Manipulation" },
    { value = "marriage", label = "Marriage" },
    { value = "martial arts", label = "Martial arts" },
    { value = "mastermind protagonist", label = "Mastermind protagonist" },
    { value = "mecha", label = "Mecha" },
    { value = "medieval fantasy", label = "Medieval fantasy" },
    { value = "mental breakdown", label = "Mental breakdown" },
    { value = "mercenaries", label = "Mercenaries" },
    { value = "merchant life", label = "Merchant life" },
    { value = "military", label = "Military" },
    { value = "military setting", label = "Military setting" },
    { value = "mind break", label = "Mind break" },
    { value = "modern world", label = "Modern world" },
    { value = "monster girls", label = "Monster girls" },
    { value = "monster protagonist", label = "Monster protagonist" },
    { value = "moral dilemmas", label = "Moral dilemmas" },
    { value = "morally gray protagonist", label = "Morally gray protagonist" },
    { value = "multiple protagonists", label = "Multiple protagonists" },
    { value = "mystery", label = "Mystery" },
    { value = "naive protagonist", label = "Naive protagonist" },
    { value = "necromancy", label = "Necromancy" },
    { value = "negotiation", label = "Negotiation" },
    { value = "nobles", label = "Nobles" },
    { value = "non-consensual", label = "Non-consensual" },
    { value = "non-human protagonist", label = "Non-human protagonist" },
    { value = "ntr", label = "Ntr" },
    { value = "obsession", label = "Obsession" },
    { value = "obsessive love", label = "Obsessive love" },
    { value = "orcs", label = "Orcs" },
    { value = "orphan protagonist", label = "Orphan protagonist" },
    { value = "overpowered protagonist", label = "Overpowered protagonist" },
    { value = "parallel world", label = "Parallel world" },
    { value = "parody", label = "Parody" },
    { value = "police", label = "Police" },
    { value = "political intrigue", label = "Political intrigue" },
    { value = "political marriage", label = "Political marriage" },
    { value = "politics", label = "Politics" },
    { value = "polyamory", label = "Polyamory" },
    { value = "possessive love", label = "Possessive love" },
    { value = "post-apocalyptic", label = "Post-apocalyptic" },
    { value = "prince protagonist", label = "Prince protagonist" },
    { value = "princess protagonist", label = "Princess protagonist" },
    { value = "progression fantasy", label = "Progression fantasy" },
    { value = "prostitution", label = "Prostitution" },
    { value = "prostitution arc", label = "Prostitution arc" },
    { value = "psychological", label = "Psychological" },
    { value = "rape", label = "Rape" },
    { value = "rebels", label = "Rebels" },
    { value = "reconciliation", label = "Reconciliation" },
    { value = "redemption", label = "Redemption" },
    { value = "regression", label = "Regression" },
    { value = "reincarnated villainess", label = "Reincarnated villainess" },
    { value = "reincarnation", label = "Reincarnation" },
    { value = "revenge", label = "Revenge" },
    { value = "revenge driven", label = "Revenge driven" },
    { value = "reverse harem", label = "Reverse harem" },
    { value = "romance", label = "Romance" },
    { value = "royalty", label = "Royalty" },
    { value = "ruthless protagonist", label = "Ruthless protagonist" },
    { value = "saintess protagonist", label = "Saintess protagonist" },
    { value = "satire", label = "Satire" },
    { value = "scheming", label = "Scheming" },
    { value = "school setting", label = "School setting" },
    { value = "sci-fi", label = "Sci-fi" },
    { value = "sci-fi setting", label = "Sci-fi setting" },
    { value = "second chance", label = "Second chance" },
    { value = "secret organization", label = "Secret organization" },
    { value = "serial killer", label = "Serial killer" },
    { value = "sex slavery", label = "Sex slavery" },
    { value = "sex work", label = "Sex work" },
    { value = "shop owner", label = "Shop owner" },
    { value = "simulation", label = "Simulation" },
    { value = "skill system", label = "Skill system" },
    { value = "slave heroine", label = "Slave heroine" },
    { value = "slice of life", label = "Slice of life" },
    { value = "slime", label = "Slime" },
    { value = "slow burn", label = "Slow burn" },
    { value = "smut", label = "Smut" },
    { value = "soulmate", label = "Soulmate" },
    { value = "space opera", label = "Space opera" },
    { value = "space travel", label = "Space travel" },
    { value = "spider", label = "Spider" },
    { value = "spies", label = "Spies" },
    { value = "spirits", label = "Spirits" },
    { value = "stats window", label = "Stats window" },
    { value = "steampunk", label = "Steampunk" },
    { value = "strategy", label = "Strategy" },
    { value = "summoner", label = "Summoner" },
    { value = "summoning", label = "Summoning" },
    { value = "super soldiers", label = "Super soldiers" },
    { value = "superhero setting", label = "Superhero setting" },
    { value = "survival combat", label = "Survival combat" },
    { value = "suspense", label = "Suspense" },
    { value = "swordsmanship", label = "Swordsmanship" },
    { value = "system", label = "System" },
    { value = "tactics", label = "Tactics" },
    { value = "talent growth", label = "Talent growth" },
    { value = "thriller", label = "Thriller" },
    { value = "time loop", label = "Time loop" },
    { value = "time travel", label = "Time travel" },
    { value = "torture", label = "Torture" },
    { value = "tower", label = "Tower" },
    { value = "toxic relationship", label = "Toxic relationship" },
    { value = "trade", label = "Trade" },
    { value = "tragedy", label = "Tragedy" },
    { value = "tragic protagonist", label = "Tragic protagonist" },
    { value = "training arc", label = "Training arc" },
    { value = "transmigration", label = "Transmigration" },
    { value = "trauma", label = "Trauma" },
    { value = "ts", label = "Ts" },
    { value = "undead", label = "Undead" },
    { value = "undead protagonist", label = "Undead protagonist" },
    { value = "underworld", label = "Underworld" },
    { value = "underworld setting", label = "Underworld setting" },
    { value = "urban fantasy", label = "Urban fantasy" },
    { value = "vampire", label = "Vampire" },
    { value = "villain protagonist", label = "Villain protagonist" },
    { value = "violence", label = "Violence" },
    { value = "virtual reality", label = "Virtual reality" },
    { value = "virtual world", label = "Virtual world" },
    { value = "war arc", label = "War arc" },
    { value = "war strategy", label = "War strategy" },
    { value = "warrior protagonist", label = "Warrior protagonist" },
    { value = "weak to strong", label = "Weak to strong" },
    { value = "werewolf", label = "Werewolf" },
    { value = "wholesome", label = "Wholesome" },
    { value = "wolf girl", label = "Wolf girl" },
    { value = "wuxia", label = "Wuxia" },
    { value = "xianxia", label = "Xianxia" },
    { value = "yaoi", label = "Yaoi" },
    { value = "yuri", label = "Yuri" },
}

function getFilterList()
    return {
        {
            type         = "select",
            key          = "sort",
            label        = "Sort By",
            defaultValue = "popular",
            options = {
                { value = "popular",      label = "Popular (30d)" },
                { value = "popular7",     label = "Trending (7d)" },
                { value = "popular90",    label = "Popular (90d)" },
                { value = "popular365",   label = "Popular (1y)" },
                { value = "popular_all",  label = "Popular (all time)" },
                { value = "newest",       label = "Newest added" },
                { value = "updated",      label = "Recently updated" },
                { value = "rating",       label = "Highest rated" },
                { value = "oldest",       label = "Oldest first" },
                { value = "title",        label = "Title A-Z" },
                { value = "chapters_desc", label = "Most chapters" },
                { value = "chapters_asc", label = "Fewest chapters" },
                { value = "year_desc",    label = "Year (newest)" },
                { value = "year_asc",     label = "Year (oldest)" },
                { value = "relevance",    label = "Best match (needs search text)" },
                { value = "updates",      label = "Release feed (20 at a time)" },
            },
        },
        {
            type         = "select",
            key          = "feed",
            label        = "Feed (only for the release feed)",
            defaultValue = "all",
            options = {
                { value = "all",       label = "All releases" },
                { value = "updates",   label = "Novel updates" },
                { value = "new-novel", label = "New novels" },
            },
        },
        {
            type         = "select",
            key          = "quality",
            label        = "Translation Quality",
            defaultValue = "all",
            options = {
                { value = "all",      label = "All" },
                { value = "standard", label = "Hide low quality" },
                { value = "low",      label = "Only low quality" },
            },
        },
        {
            type         = "select",
            key          = "country",
            label        = "Country",
            defaultValue = "",
            options = {
                { value = "",      label = "Any" },
                { value = "korea", label = "Korea" },
                { value = "china", label = "China" },
                { value = "japan", label = "Japan" },
            },
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options = {
                { value = "",          label = "Any" },
                { value = "ongoing",   label = "Ongoing" },
                { value = "completed", label = "Completed" },
                { value = "hiatus",    label = "Hiatus" },
                { value = "dropped",   label = "Dropped" },
            },
        },
        {
            type    = "tristate",
            key     = "genres",
            label   = "Genres",
            options = GENRE_OPTIONS,
        },
        {
            type         = "select",
            key          = "genre_mode",
            label        = "Genre Match",
            defaultValue = "and",
            options = {
                { value = "and", label = "All selected" },
                { value = "or",  label = "Any selected" },
            },
        },
        {
            type        = "tag_input",
            key         = "tags",
            label       = "Tags",
            allowCustom = true,
            options     = TAG_OPTIONS,
        },
        {
            type        = "tag_input",
            key         = "exclude_tags",
            label       = "Exclude tags",
            allowCustom = true,
            options     = TAG_OPTIONS,
        },
        {
            type         = "select",
            key          = "tag_mode",
            label        = "Tag Match",
            defaultValue = "and",
            options = {
                { value = "and", label = "All selected" },
                { value = "or",  label = "Any selected" },
            },
        },
        {
            type         = "text",
            key          = "chapters_min",
            label        = "Min Chapters",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "chapters_max",
            label        = "Max Chapters",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "year_from",
            label        = "Year From",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "year_to",
            label        = "Year To",
            defaultValue = "",
        },
        {
            type         = "select",
            key          = "letter",
            label        = "Title starts with",
            defaultValue = "",
            options = {
                { value = "", label = "Any" },
                { value = "A", label = "A" }, { value = "B", label = "B" },
                { value = "C", label = "C" }, { value = "D", label = "D" },
                { value = "E", label = "E" }, { value = "F", label = "F" },
                { value = "G", label = "G" }, { value = "H", label = "H" },
                { value = "I", label = "I" }, { value = "J", label = "J" },
                { value = "K", label = "K" }, { value = "L", label = "L" },
                { value = "M", label = "M" }, { value = "N", label = "N" },
                { value = "O", label = "O" }, { value = "P", label = "P" },
                { value = "Q", label = "Q" }, { value = "R", label = "R" },
                { value = "S", label = "S" }, { value = "T", label = "T" },
                { value = "U", label = "U" }, { value = "V", label = "V" },
                { value = "W", label = "W" }, { value = "X", label = "X" },
                { value = "Y", label = "Y" }, { value = "Z", label = "Z" },
            },
        },
        {
            type         = "text",
            key          = "author",
            label        = "Author",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "uploader",
            label        = "Uploader",
            defaultValue = "",
        },
        {
            type         = "text",
            key          = "translator_group",
            label        = "Translator Group",
            defaultValue = "",
        },
        {
            type         = "select",
            key          = "read_only",
            label        = "Read Mode",
            defaultValue = "any",
            options = {
                { value = "any", label = "Any" },
                { value = "no",  label = "Downloadable EPUB" },
                { value = "yes", label = "Read only" },
            },
        },
        {
            type         = "switch",
            key          = "has_images",
            label        = "Image chapters only",
            defaultValue = false,
        },
    }
end
