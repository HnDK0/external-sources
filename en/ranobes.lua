-- ── Metadata ──────────────────────────────────────────────────────────────────
-- Ranobes (ranobes.net) — English-translated web novels. DLE engine + DLE Filter module.
--   Catalog  : /novels/ = newest novels first (10 per page, 400+ pages) with cover and rating
--   Search   : the l.title filter (the native /search/ is filled by JS and ships no results)
--   Filters  : /f/key=value/…/sort=date/order=desc  (format copied from a real site URL)
--   Book page: /novels/<id>-<slug>.html
--   Chapters : /chapters/<id>/page/N/ → window.__DATA__ (JSON), newest first
--   Text     : #arrticle (<p> + .free-support-top ad blocks)
-- Mirrors (ranobes.net / ranobes.top) exist: every URL is normalised to baseUrl.
--
-- Site anti-bot: the CMS' own captcha (canvas `vb_custom_captcha`; ~40-60 requests per window).
-- The engine detects it via 503 + Server: ddos-guard and via `cf_options.trigger_markers`; since it
-- is a human captcha, the solver skips the hidden phase and opens the visible WebView.
-- The Full chapter list is fetched in batches of 6 pages with 0.8 s between requests.
id       = "ranobes"
name     = "Ranobes"
version  = "1.1.3"
baseUrl  = "https://ranobes.net"
language = "en"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/ranobes.png"

-- `whitelist = true` disables ALL engine detection (verdict=none): the captcha 503 was returned as
-- content and the reader never offered to solve it. Trigger markers make the engine recognise the
-- site's own captcha (503 without cf_clearance) and open the visible WebView.
cf_options = {
    trigger_markers = { 'vb_custom_captcha', 'vb-custom-captcha', 'vb_challenge' },
}

-- ── Helpers ───────────────────────────────────────────────────────────────────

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

-- Absolute links take the domain the page was served from. They are rewritten to the plugin domain
-- so a book's identity (its URL) does not change with the mirror.
local function toBase(u)
    if not u or u == "" then return "" end
    return (regex_replace(absUrl(u), "^https?://(?:www\\.)?ranobes\\.[a-z]+", baseUrl))
end

-- Current milliseconds (seconds are converted if the engine ever returns them)
local function nowMs()
    local t = os_time()
    if t < 100000000000 then t = t * 1000 end
    return t
end

-- Request pacing. Measured against the site: the ceiling is the number of requests per window
-- (~63 pages at 0.8 s; page 64 already gets the image captcha), not time; a pause does not reset
-- it (the captcha does not clear on its own, not even with a fresh browser_check). The Full list is
-- fetched in batches of 6 pages with FULL_REQUEST_GAP_MS between requests; every other request uses
-- MIN_GAP_MS and honours Retry-After on 429/503.
local MIN_GAP_MS = 1500
local FULL_REQUEST_GAP_MS = 800
local FULL_BURST_CHUNK = 6
local _lastReq = 0
local function throttle(gapMs)
    local gap = gapMs or MIN_GAP_MS
    local wait = gap - (nowMs() - _lastReq)
    if wait > 0 then sleep(math.floor(wait)) end
    _lastReq = nowMs()
end

-- Is this the site's challenge page? The real one has no #vb-challenge-form (old comment):
-- it is "Just a moment..." with browser_check=v1:<ts>.<hmac>, the vb_ok cookie and a canvas captcha.
local function isSecurityCheck(body)
    if not body or body == "" then return false end
    return body:find("vb-challenge-form", 1, true) ~= nil
        or body:find("vb_challenge", 1, true) ~= nil
        or body:find("vb-custom-captcha", 1, true) ~= nil
        or body:find("browser_check=v1:", 1, true) ~= nil
end

-- If the app's bypass could not clear the challenge, http_get returns code = -1 with the exception message
local function bypassFailed(r)
    return r ~= nil and r.code == -1
        and tostring(r.body or ""):lower():find("cloudflare verification failed", 1, true) ~= nil
end

local function isChallenge(r)
    return r ~= nil and (isSecurityCheck(r.body) or bypassFailed(r))
end

-- The engine reports an unsolved challenge as a table {success=false, errorType=...}: the body is the
-- exception message, not the page, so the body markers never match it.
local function isChallengeResult(r)
    return isChallenge(r) or (r ~= nil and r.errorType == "CfChallengeRequired")
end

-- Case-insensitive header lookup: the engine hands r.headers over exactly as received.
local function headerOf(r, name)
    local h = r and r.headers
    if type(h) ~= "table" then return nil end
    for k, v in pairs(h) do
        if tostring(k):lower() == name then return tostring(v) end
    end
    return nil
end

-- A 429 carries Retry-After with a real countdown (64→50→35→19→200): sleeping less only burns
-- requests and escalates to the captcha; sleeping that and retrying leaves the site at 200.
local MAX_WAIT_MS = 70000   -- a single http_get must stay clear of the engine's 90 s call budget
local function retryAfterMs(r)
    local n = tonumber((headerOf(r, "retry-after") or ""):match("%d+"))
    if n and n > 0 then return math.min(n * 1000, MAX_WAIT_MS) end
    return 15000
end

-- GET with pacing and a Retry-After wait. A captcha is NEVER retried: a human solves it
-- (finishCall opens the URL in the WebView) and the next call reuses the stored vb_ok cookie.
local function httpGet(url, gapMs)
    local r
    for attempt = 1, 3 do
        throttle(gapMs)
        r = http_get(url)
        if isSecurityCheck(r.body) then return r end
        if r.success then return r end
        if r.code ~= 429 and r.code ~= 503 then return r end
        local wait = retryAfterMs(r)
        log_info("ranobes: HTTP " .. tostring(r.code) .. " on " .. url .. " — waiting " .. wait .. " ms")
        sleep(wait)
    end
    return r
end

-- URL of the last challenge seen during the current call. The entry points the engine checks
-- (catalog, parsePage, getChapterText) turn it into a dialog with a button to the WebView.
local _challengeUrl = nil

local CHALLENGE_TITLE = "Ranobes — captcha"
local CHALLENGE_TEXT  = "Ranobes wants its captcha for your IP: the site counts requests per window"
    .. " (~40) and blocks for several minutes once you pass it (it sends Retry-After: 60; in practice it lasts longer).\n\n"
    .. "Tap «Open», solve it in the WebView (the vb_ok cookie is kept) and try again. "
    .. "If you would rather not solve it: do not keep retrying during the wait (that extends the block), "
    .. "wait 5 minutes and try again."

local function reportSecurityCheck(url)
    _challengeUrl = url
    log_error("ranobes: site captcha at " .. tostring(url)
        .. " — solve it once in the WebView or wait ~5 minutes")
end

local function beginCall() _challengeUrl = nil end

local function finishCall()
    if not _challengeUrl then return end
    local url = _challengeUrl
    _challengeUrl = nil
    show_error(CHALLENGE_TITLE, CHALLENGE_TEXT, url)
end

-- Book page cache (title/cover/description/genres/status/rating). NEVER for chapters.
local _pageCache = {}
local function fetchPage(url)
    if _pageCache[url] then return _pageCache[url] end
    local r = httpGet(url)
    if isChallengeResult(r) then
        reportSecurityCheck(url)
        return nil
    end
    if r.success then
        _pageCache[url] = r.body
        return r.body
    end
    return nil
end

-- numeric novel id: /novels/1207224-my-strange-life-role-playing-game.html → 1207224
local function bookIdOf(bookUrl)
    local s = tostring(bookUrl or "")
    return s:match("/novels/(%d+)%-") or s:match("/novels/(%d+)")
end

-- Encode a value for a path segment (spaces as %20, never "+")
local function enc(v)
    -- path-segment encoding on top of the shared catalog lib (space as %20)
    return (tostring(LIB("catalog").urlEncode(tostring(v))):gsub("%+", "%%20"))
end

-- Cover stored as a style: style="background-image: url(https://…/x.webp);"
local function coverFromStyle(style)
    if not style or style == "" then return "" end
    local u = style:match("url%(%s*['\"]?([^'\")%s]+)")
    if not u then return "" end
    return toBase(u)
end

-- ── Text cleanup ─────────────────────────────────────────────────────────────

local function applyStandardContentTransforms(text)
    if not text or text == "" then return "" end
    text = string_normalize(text)
    text = regex_replace(text, "\\r\\n?", "\n")
    local domain = baseUrl:gsub("https?://", ""):gsub("^www%.", ""):gsub("/$", "")
    text = regex_replace(text, "(?i)" .. domain .. ".*?\\n", "")
    text = regex_replace(text, "(?i)\\A[\\s\\p{Z}\\uFEFF]*((Chapter\\s+\\d+)[^\\n\\r]*[\\n\\r\\s]*)+", "")
    -- Credits like "Translator: X" (the colon matters: without it legitimate prose would be cut)
    text = regex_replace(text, "(?im)^\\s*(Translator|Editor|Proofreader)\\s*:[^\\n\\r]{0,70}(\\r?\\n|$)", "")
    text = regex_replace(text, "\\n{3,}", "\n\n")
    return string_trim(text)
end

local function cleanDescription(text)
    if not text or text == "" then return "" end
    text = string_normalize(text)
    text = regex_replace(text, "\\r\\n?", "\n")
    text = regex_replace(text, "\\n{3,}", "\n\n")
    return string_trim(text)
end

-- ── Listing cards ─────────────────────────────────────────────────────────────

-- Is there a next page? In the DLE pagination bar the arrow is a link only when one exists.
local function hasNextLink(body)
    return html_select_first(body, ".page_next a[href]") ~= nil
end

-- The cover is an <img src> in listings and a style="background-image: url(…)" on the book page.
local function coverFrom(fragment)
    local u = html_attr(fragment, "img.cover__img", "src") or html_attr(fragment, "img", "src") or ""
    if u == "" then u = coverFromStyle(html_attr(fragment, "figure.cover", "style")) end
    if u == "" then u = coverFromStyle(html_attr(fragment, "i.cover", "style")) end
    return u ~= "" and toBase(u) or ""
end

-- /novels/, /f/…, /search/…: article.shortstory with the title in h2.title a
local function parseArticles(body)
    local cards = html_select(body, "article.shortstory")
    if #cards == 0 then cards = html_select(body, "article.block.story") end

    local items, seen = {}, {}
    for _, card in ipairs(cards) do
        local a = html_select_first(card.html, ".title a[href]")
        if a then
            local url = toBase(a.href)
            -- only novel pages (/novels/<id>-<slug>.html)
            if url:match("/novels/%d+%-") and not seen[url] then
                local title = string_clean(a.text)
                if title ~= "" then
                    seen[url] = true
                    local item = { title = title, url = url }
                    local cover = coverFrom(card.html)
                    if cover ~= "" then item.cover = cover end
                    local r = html_select_first(card.html, ".rate-drop strong")
                    local rating = r and string_clean(r.text) or ""
                    if rating ~= "" and rating ~= "0" then item.rating = rating end
                    table.insert(items, item)
                end
            end
        end
    end
    return items
end

-- Fetch a listing page and parse it with `parser`. An out-of-range page (404) is the end.
local function fetchList(url, parser)
    local r = httpGet(url)
    if isChallengeResult(r) then
        reportSecurityCheck(url)
        return { items = {}, hasNext = false }
    end
    if not r.success then
        if r.code ~= 404 then
            log_error("ranobes: HTTP " .. tostring(r.code) .. " on " .. url)
        end
        return { items = {}, hasNext = false }
    end
    local items = parser(r.body)
    if #items == 0 then
        log_info("ranobes: 0 results on " .. url .. " (body=" .. #r.body .. " bytes)")
    end
    -- shared "#items > 0" half + the site's own DLE nav-arrow check
    return { items = items, hasNext = (LIB("catalog").hasNextPage(items) and hasNextLink(r.body)) }
end

local function pagePath(base, page)
    if page > 1 then return base .. "page/" .. page .. "/" end
    return base
end

-- ── Catalog ───────────────────────────────────────────────────────────────────
-- /novels/ = newest novels first, with cover and rating. (/updates/ was dropped: its rows link to
-- the chapter and carry no rating, so the catalog showed up without one.)

function getCatalogList(index)
    beginCall()
    local res = fetchList(pagePath(baseUrl .. "/novels/", LIB("catalog").nextIndex(index)), parseArticles)
    finishCall()
    return res
end

-- ── Filters: DLE Filter module URL ────────────────────────────────────────────
-- Real format copied from the site:
--   /f/b.languages=English/g.translater=1/n.events=Harem/n.genre=Adult/v.genre=Yaoi/
--      v.languages=Korean%2CJapanese/sort=date/order=desc
-- Prefixes: n.=include, v.=exclude, b.=languages (include), f.=from, t.=to, l.=contains,
-- g.=checkbox (1). Several values of one key are separated by %2C. The form's "a;b" order is
-- split into sort=a/order=b. Page N goes last: …/page/N/

local DEFAULT_SORT = "date;desc"

local function csv(values)
    local out = {}
    for _, v in ipairs(values or {}) do table.insert(out, enc(v)) end
    return table.concat(out, "%2C")
end

-- specs: { {key, valueString}, … } already in the alphabetical order the site uses; sort = "a;b"
local function buildFilterUrl(specs, sort, page)
    local segs = {}
    for _, kv in ipairs(specs) do
        if kv[2] and kv[2] ~= "" then table.insert(segs, kv[1] .. "=" .. kv[2]) end
    end

    sort = sort or DEFAULT_SORT
    if #segs == 0 and sort == DEFAULT_SORT then
        return pagePath(baseUrl .. "/novels/", page)
    end

    local sortKey, sortDir = sort:match("^([^;]+);(.+)$")
    if not sortKey then sortKey = sort end
    if sortKey ~= "" then table.insert(segs, "sort=" .. enc(sortKey)) end
    if sortDir then table.insert(segs, "order=" .. enc(sortDir)) end

    local url = baseUrl .. "/f/" .. table.concat(segs, "/")
    if page > 1 then url = url .. "/page/" .. page .. "/" end
    return url
end

-- ── Search ────────────────────────────────────────────────────────────────────
-- The native search (/search/<query>/) fills its results with JavaScript: the HTML arrives with
-- "found 0 novels" and nothing else, so it is useless from a plugin. The catalog's
-- "Novel title must contain" filter (l.title) is used instead: it returns the list already built in
-- the HTML with the same cards. It matches the whole phrase inside the title (not loose words in
-- any order) and sorts by popularity so the best-known results come first.

local SEARCH_SORT = "news_read;desc"

function getCatalogSearch(index, query)
    local q = string_trim(query or "")
    if q == "" then return { items = {}, hasNext = false } end
    beginCall()
    local url = buildFilterUrl({ { "l.title", enc(q) } }, SEARCH_SORT, LIB("catalog").nextIndex(index))
    local res = fetchList(url, parseArticles)
    finishCall()
    return res
end

-- ── Book details ──────────────────────────────────────────────────────────────

function getBookTitle(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end

    -- the h1 carries a subtitle (original title) and a hidden separator: drop both
    local h1 = html_select_first(body, "h1.title")
    if h1 then
        local t = string_clean(html_text(html_remove(h1.html, ".subtitle", "[hidden]")))
        if t ~= "" then return t end
    end
    local og = html_attr(body, "meta[property='og:title']", "content")
    if og and og ~= "" then return string_clean(og) end
    return nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end

    local cover = html_attr(body, "meta[property='og:image']", "content") or ""
    if cover ~= "" then return toBase(cover) end
    cover = coverFromStyle(html_attr(body, ".r-fullstory-poster figure.cover", "style"))
    return cover ~= "" and cover or nil
end

-- The synopsis ends with a "WebNovels and Books · <category>" footer (span.grey) that is not part of the text.
function getBookDescription(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end

    local el = html_select_first(body, ".r-desription .moreless")
        or html_select_first(body, ".r-desription .cont-text")
    if el then
        local text = cleanDescription(html_text(html_remove(el.html, "span.grey", "script", "style")))
        if text ~= "" then return text end
    end
    local og = html_attr(body, "meta[property='og:description']", "content") or ""
    og = cleanDescription(og)
    return og ~= "" and og or nil
end

function getBookGenres(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end

    -- string_clean + drop empties/dupes — shared meta lib (site order kept).
    return LIB("meta").collectGenres(html_select(body, "#mc-fs-genre a"), { clean = true })
end

function getBookRating(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".rate-stat-num .bold")
    local rating = el and string_clean(el.text) or ""
    if rating == "" then
        local m = regex_match(body, "\"ratingValue\"\\s*:\\s*\"([0-9.]+)\"")
        rating = (m and m[1]) or ""
    end
    if rating == "" or rating == "0" then return nil end
    return rating
end

-- Original status ("Status in COO" row: Ongoing / Completed / Hiatus / Dropped)
function getBookStatus(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    for _, li in ipairs(html_select(body, ".r-fullstory-spec li")) do
        if string_starts_with(string_clean(li.text), "Status in COO") then
            local a = html_select_first(li.html, "a")
            if a then return LIB("meta").status(a.text) end
        end
    end
    return nil
end

-- Author(s): the "Authors:" row (names sit in comma-separated links)
function getBookAuthor(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    for _, li in ipairs(html_select(body, ".r-fullstory-spec li")) do
        if string_starts_with(string_clean(li.text), "Authors:") then
            local names = {}
            for _, a in ipairs(html_select(li.html, "a")) do
                local name = string_clean(a.text)
                if name ~= "" then table.insert(names, name) end
            end
            if #names > 0 then return table.concat(names, ", ") end
        end
    end
    return nil
end

-- Book-page rows without a getter of their own go to BookMeta.extras (MiruTime extension)
function getBookExtras(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local extras = {}

    local sub = html_select_first(body, "h1.title span.subtitle")
    if sub then
        local alt = string_clean(html_text(html_remove(sub.html, "p")))
        if alt ~= "" then extras["Alt Title"] = alt end
    end

    local labels = {
        ["Status in COO"]      = "Status in COO",
        ["In original"]        = "In Original",
        ["Translated"]         = "Translated",
        ["Year of publishing"] = "Year",
        ["Language"]           = "Language",
        ["Translator"]         = "Translator",
        ["Publishers"]         = "Publishers",
    }
    for _, li in ipairs(html_select(body, ".r-fullstory-spec li")) do
        local k, v = string_clean(li.text):match("^([^:]+):%s*(.+)$")
        if k and v and labels[k] then extras[labels[k]] = v end
    end

    return extras
end

-- ── Chapters ──────────────────────────────────────────────────────────────────
-- /chapters/<id>/ (and /chapters/<id>/page/N/) embeds the chapter JSON in
-- <script id="chapters-data"> (plus window.__DATA__, now a JSON.parse of that block): { chapters:[…],
-- pages_count, count_all, … } with the NEWEST chapter first. Site page 1 = the newest ones. The engine
-- wants page 1 = the OLDEST, so parsePage flips both the page order and the order inside a page.

-- Chapter JSON. The site serves the <script id="chapters-data">{…}</script> block and leaves
-- window.__DATA__ as a JSON.parse of that same block; older versions embedded the JSON directly in
-- window.__DATA__ = {…}. Both shapes are accepted.
local function extractData(body)
    if not body then return nil end

    local tag = body:find('id="chapters-data"', 1, true)
    if tag then
        local open = body:find(">", tag, true)
        local close = open and body:find("</script>", open, true)
        if close then
            local ok, data = pcall(json_parse, body:sub(open + 1, close - 1))
            if ok and type(data) == "table" then return data end
        end
    end

    local s = body:find("window.__DATA__", 1, true)
    if not s then return nil end
    local open = body:find("{", s, true)
    if not open then return nil end
    local close = body:find("</script>", open, true)
    local chunk = close and body:sub(open, close - 1) or body:sub(open)
    local last = chunk:match("^.*()}")
    if not last then return nil end
    local ok, data = pcall(json_parse, chunk:sub(1, last))
    return ok and type(data) == "table" and data or nil
end

-- Rows { title, url, date } in site order (newest first)
local function rowsFromData(data)
    local rows = {}
    if type(data) ~= "table" or type(data.chapters) ~= "table" then return rows end
    for _, ch in ipairs(data.chapters) do
        local url = toBase(ch.link or "")
        if url ~= "" then
            local title = string_clean(ch.title or "")
            if title == "" then title = url:match("/(%d+)%.html") or url end
            table.insert(rows, { title = title, url = url, date = tostring(ch.date or "") })
        end
    end
    return rows
end

local function chaptersUrl(id, sitePage)
    local url = baseUrl .. "/chapters/" .. id .. "/"
    if sitePage > 1 then url = url .. "page/" .. sitePage .. "/" end
    return url
end

-- One site page → __DATA__ table or nil (httpGet already paces and honours Retry-After)
local function fetchChapterData(id, sitePage)
    local url = chaptersUrl(id, sitePage)
    local r = httpGet(url)
    if isChallengeResult(r) then
        reportSecurityCheck(url)
        return nil
    end
    if r.success then
        local data = extractData(r.body)
        if data and type(data.chapters) == "table" then return data end
        log_error("ranobes: no valid window.__DATA__ on " .. url)
        return nil
    end
    if r.code ~= 404 then
        log_error("ranobes: HTTP " .. tostring(r.code) .. " on " .. url)
    end
    return nil
end

-- Site page 1 + page count, short-lived (60 s): the total is stable during one engine pass and a
-- later refresh reads it again.
local _chCache = {}
local function firstChapterData(id)
    local entry = _chCache[id]
    local now = nowMs()
    if entry and now - entry.t < 60000 then return entry end
    local d = fetchChapterData(id, 1)
    if not d then return nil end
    local total = math.floor(tonumber(d.pages_count) or 1)
    if total < 1 then total = 1 end
    entry = { t = now, total = total, data = d }
    _chCache[id] = entry
    return entry
end

local function reversed(rows)
    local out = {}
    for i = #rows, 1, -1 do table.insert(out, rows[i]) end
    return out
end

local function stripDates(rows)
    local out = {}
    for _, r in ipairs(rows) do table.insert(out, { title = r.title, url = r.url }) end
    return out
end

-- Full mode: the real list (site titles and URLs). Not the default (see Lite below).
local _fullCache = {}

-- Fetch up to FULL_BURST_CHUNK site pages around `sitePage` (newest to oldest) and cache them: the
-- engine consumes pages in descending order, so the next parsePage calls come from the cache.
local function fullPageData(id, sitePage, total, firstData)
    if sitePage == 1 then return firstData end
    local cache = _fullCache[id]
    if not cache or cache.total ~= total then
        cache = { total = total, bySite = {} }
        _fullCache[id] = cache
    end
    if cache.bySite[sitePage] then return cache.bySite[sitePage] end
    local last = math.max(1, sitePage - FULL_BURST_CHUNK + 1)
    local urls, pages = {}, {}
    for p = sitePage, last, -1 do
        urls[#urls + 1] = chaptersUrl(id, p)
        pages[#pages + 1] = p
    end
    for i = 1, #urls do
        local r = httpGet(urls[i], FULL_REQUEST_GAP_MS)
        if isChallengeResult(r) then
            reportSecurityCheck(urls[i])
        elseif r.success then
            local data = extractData(r.body)
            if data and type(data.chapters) == "table" then
                cache.bySite[pages[i]] = data
            end
        end
    end
    return cache.bySite[sitePage]
end

local function fullParsePage(bookUrl, page)
    local id = bookIdOf(bookUrl)
    if not id then
        log_error("ranobes: could not extract the id from " .. tostring(bookUrl))
        return nil
    end
    local first = firstChapterData(id)
    if not first then return nil end
    local total = first.total
    -- engine page 1 (oldest) ↔ last site page
    local sitePage = total - page + 1
    if sitePage < 1 or sitePage > total then return nil end
    local data = fullPageData(id, sitePage, total, first.data)
    -- nil, not an empty page: a truncated list would be persisted as complete.
    if not data then return nil end
    return { chapters = stripDates(reversed(rowsFromData(data))), totalPages = total }
end

-- ── Lite mode (default, "Chapter list" setting) ───────────────────────────────
-- The site cuts off with a captcha after ~40 requests in a window, so walking the ~57 pages of a
-- long novel does not get through. Lite builds the list with ONE request (the chapter count):
-- "Chapter 1" … "Chapter N" by position (1 = oldest), and the real chapter is resolved on open.
-- Titles are symbolic (the real one shows when the chapter opens) and the stored URL is internal
-- (?ranobes_lite=<id>-<position>), so switching modes requires re-adding the book.

local PREF_KEY       = "ranobes_chapter_list_v3"
local LITE_PAGE_SIZE = 500                                      -- chapters per virtual list "page"
local LITE_PATH      = "/templates/Dark/images/favicon.ico"     -- static file that really exists on the site

local function liteMode()
    return get_preference(PREF_KEY) ~= "full"
end

function getSettingsSchema()
    return {
        {
            key     = PREF_KEY,
            type    = "select",
            label   = "Chapter list (re-add books after changing)",
            current = get_preference(PREF_KEY) == "full" and "full" or "lite",
            options = {
                { value = "lite", label = "Lite — numbered chapters, opened on demand (1 request)" },
                { value = "full", label = "Full — real titles (captcha on long novels: ~40 requests/window)" },
            },
        },
    }
end

local function litePlaceholder(id, pos)
    return baseUrl .. LITE_PATH .. "?ranobes_lite=" .. id .. "-" .. pos
end

local function parseLiteUrl(u)
    local id, pos = tostring(u or ""):match("ranobes_lite=(%d+)%-(%d+)")
    if id then return id, tonumber(pos) end
    return nil
end

-- Chapter total the site reports (count_all); if missing, it is estimated from the pages
local function liteCount(data)
    local n = math.floor(tonumber(data and data.count_all) or 0)
    if n > 0 then return n end
    local rows = rowsFromData(data)
    local pages = math.floor(tonumber(data and data.pages_count) or 1)
    return (pages - 1) * 25 + #rows
end

-- Site pages are NOT uniform: the first carries more chapters than the rest (36 vs 25 in
-- "I Am the Fated Villain") and the JSON no longer publishes `limit`; the rest is derived from the total.
local function litePageSize(first, count)
    local n1 = #((first.data or {}).chapters or {})
    local pages = math.floor(tonumber(first.data.pages_count) or 1)
    if pages < 2 or count <= n1 then return math.max(1, count) end
    return math.max(1, math.ceil((count - n1) / (pages - 1)))
end

local function liteParsePage(bookUrl, page)
    local id = bookIdOf(bookUrl)
    if not id then
        log_error("ranobes: could not extract the id from " .. tostring(bookUrl))
        return { chapters = {}, totalPages = 1 }
    end
    local first = firstChapterData(id)
    if not first then return { chapters = {}, totalPages = 1 } end

    local count = liteCount(first.data)
    local total = math.max(1, math.ceil(count / LITE_PAGE_SIZE))
    local from = (page - 1) * LITE_PAGE_SIZE + 1
    local to = math.min(count, page * LITE_PAGE_SIZE)
    local chapters = {}
    for pos = from, to do
        table.insert(chapters, { title = "Chapter " .. pos, url = litePlaceholder(id, pos) })
    end
    return { chapters = chapters, totalPages = total }
end

-- Already fetched list pages, keyed by (book, total, page): another total shifts the positions
local _lpCache, _lpCount = {}, 0

-- { title, url } row of the chapter at position `pos` (1 = oldest), or nil
local function resolveLiteRow(id, pos)
    local first = firstChapterData(id)
    if not first then return nil end

    for attempt = 1, 3 do
        local count = liteCount(first.data)
        if pos < 1 or pos > count then
            log_error("ranobes: chapter " .. pos .. " does not exist (the site reports " .. count .. ")")
            return nil
        end

        local n1 = #((first.data or {}).chapters or {})
        local tail = count - n1                 -- last position that falls on site page 1
        local sitePage, inPage
        if pos > tail then
            sitePage = 1
            inPage = count - pos + 1            -- page 1 runs newest to oldest
        else
            local ps = litePageSize(first, count)
            local idx = tail - pos              -- 0 = first row of page 2
            sitePage = 2 + math.floor(idx / ps)
            inPage = idx % ps + 1
        end

        local data
        if sitePage == 1 then
            data = first.data
        else
            local key = id .. ":" .. count .. ":" .. sitePage
            data = _lpCache[key]
            if not data then
                data = fetchChapterData(id, sitePage)
                if not data then return nil end
                if _lpCount >= 12 then _lpCache, _lpCount = {}, 0 end
                _lpCache[key] = data
                _lpCount = _lpCount + 1
            end
        end

        if liteCount(data) == count and #((data or {}).chapters or {}) >= inPage then
            return rowsFromData(data)[inPage]
        end
        -- the site changed the total between page 1 and this one: re-read page 1 and recount
        _chCache[id] = nil
        first = firstChapterData(id)
        if not first then return nil end
    end
    return nil
end

function parsePage(bookUrl, page)
    beginCall()
    local lite = liteMode()
    log_info("ranobes: chapter list mode " .. (lite and "lite" or "full") .. " (page " .. tostring(page) .. ")")
    local res
    if lite then
        res = liteParsePage(bookUrl, page)
    else
        res = fullParsePage(bookUrl, page)
    end
    finishCall()
    return res
end

-- Last update date = date of the newest chapter (YYYY-MM-DD)
function getBookLastUpdate(bookUrl)
    local id = bookIdOf(bookUrl)
    if not id then return nil end
    local first = firstChapterData(id)
    if not first then return nil end
    local rows = rowsFromData(first.data)
    if #rows == 0 then return nil end
    -- ISO date from the chapter row -> "YYYY-MM-DD" (shared meta lib).
    return LIB("meta").normalizeDate(rows[1].date)
end

-- ── Chapter text ──────────────────────────────────────────────────────────────
-- #arrticle holds loose <p> tags, ad blocks (div.free-support-top) and, after an ad is removed,
-- sometimes a dialogue line WITHOUT <p> (bare text between two </p><p>). Those lines are wrapped in
-- their own <p> before extracting text; otherwise they would glue onto the next paragraph.

local function wrapBareText(inner)
    local function wrap(a, t, b) return a .. "<p>" .. t .. "</p>" .. b end
    -- bare text between a </p> and a <p>
    inner = inner:gsub("(</p>)%s*([^<>%s][^<>]*)%s*(<p>)", wrap)
    -- bare text at the start
    inner = inner:gsub("^%s*([^<>%s][^<>]*)%s*(<p>)", function(t, b) return "<p>" .. t .. "</p>" .. b end)
    -- bare text at the end
    inner = inner:gsub("(</p>)%s*([^<>%s][^<>]*)%s*$", function(a, t) return a .. "<p>" .. t .. "</p>" end)
    return inner
end

-- Text of an already downloaded chapter page
local function chapterTextFromHtml(html, url)
    local cleaned = html_remove(html,
        "script", "style", "ins", "iframe",
        ".free-support-top", "[id^=bg-ssp]", ".adsbygoogle"
    )

    local el = html_select_first(cleaned, "#arrticle")
    if not el then el = html_select_first(cleaned, "div.text") end
    if not el then
        log_error("ranobes: no #arrticle on " .. tostring(url))
        return ""
    end

    return applyStandardContentTransforms(html_text(wrapBareText(el.html)))
end

-- Lite mode: the internal URL carries (book, position); here it is resolved and the real chapter fetched
local function liteChapterText(id, pos)
    local row = resolveLiteRow(id, pos)
    if not row then
        log_error("ranobes: could not locate chapter " .. tostring(pos) .. " of book " .. tostring(id))
        return ""
    end
    local r = httpGet(row.url)
    if isChallengeResult(r) then
        reportSecurityCheck(row.url)
        return ""
    end
    if not r.success then
        log_error("ranobes: HTTP " .. tostring(r.code) .. " on " .. row.url)
        return ""
    end
    local text = chapterTextFromHtml(r.body, row.url)
    if text == "" then return "" end
    return row.title .. "\n\n" .. text
end

function getChapterText(html, url)
    beginCall()
    local text = ""
    local liteId, litePos = parseLiteUrl(url)
    if liteId then
        text = liteChapterText(liteId, litePos)
    elseif html and html ~= "" then
        if isSecurityCheck(html) then
            reportSecurityCheck(url)
        else
            text = chapterTextFromHtml(html, url)
        end
    end
    finishCall()
    return text
end

-- ── Filters ───────────────────────────────────────────────────────────────────
-- From the /novels/ form (DLE Filter). Genres, tags and languages are "include / exclude"
-- (n./v. in the URL). The lists come from the site's /tags/genre/ and /tags/events/.

local GENRES = {
    "Action", "Adult", "Adventure", "Comedy", "Drama", "Ecchi",
    "Fantasy", "Game", "Gender Bender", "Harem", "Josei", "Historical",
    "Horror", "Martial Arts", "Mature", "Mecha", "Mystery", "Psychological",
    "Romance", "School Life", "Sci-fi", "Seinen", "Shoujo", "Shounen",
    "Slice of Life", "Shounen Ai", "Sports", "Supernatural", "Smut", "Tragedy",
    "Xianxia", "Xuanhuan", "Wuxia", "Yaoi", "Yuri",
}

-- Visible label different from the value the filter understands (the site stores ":" as "&#58;"
-- and one name with a hard space)
local TAG_LABELS = {
    ["Avatar&#58; The Last Airbender"] = "Avatar: The Last Airbender",
    ["Fallout&#58; New Vegas"] = "Fallout: New Vegas",
    ["Kenichi&#58; The Mightiest Disciple"] = "Kenichi: The Mightiest Disciple",
    ["Tales of\194\160Demons and Gods"] = "Tales of Demons and Gods",
}

local TAGS = {
    "Abandoned Children", "Ability Steal", "Absent Parents", "Absolute Duo", "Abusive Characters",
    "Academy", "Accelerated Growth", "Acting", "Adapted Manhwa", "Adapted to Anime",
    "Adapted to Drama", "Adapted to Drama CD", "Adapted to Game", "Adapted to Manga", "Adapted to Manhua",
    "Adapted to Manhwa", "Adapted to Movie", "Adapted to Visual Novel", "Adopted Children", "Adopted Protagonist",
    "Adultery", "Adventurers", "Affair", "Against the Gods", "Age Progression",
    "Age Regression", "Aggressive Characters", "Akame ga Kill!", "Aladdin", "Alchemist",
    "Alchemy", "Aliens", "All-Girls School", "Alternate World", "Amnesia",
    "Amorality Protagonist", "Amusement Park", "Anal", "Ancient China", "Ancient Times",
    "Androgynous Characters", "Androids", "Angels", "Angst", "Animal Characteristics",
    "Animal Rearing", "Anti-Magic", "Anti-social Protagonist", "Antihero Protagonist", "Antique Shop",
    "Apartment Life", "Apathetic Protagonist", "Apocalypse", "Apocalyptic", "Appearance Changes",
    "Appearance Different from Actual Age", "Archery", "Aristocracy", "Arms Dealers", "Army",
    "Army Building", "Arranged Marriage", "Arrogant Characters", "Artifact Crafting", "Artifacts",
    "Artifacts Cultivation", "Artificial Intelligence", "Artists", "Asexual Protagonist", "ASOIAF",
    "Assassins", "Astrologers", "Attack on Titan", "Attractive Lead", "Autism",
    "Automatons", "Avatar", "Avatar&#58; The Last Airbender", "Average-looking Protagonist", "Award-winning Work",
    "Awkward Protagonist", "Bands", "Baseball", "Based on a Movie", "Based on a Song",
    "Based on a TV Show", "Based on a Video Game", "Based on a Visual Novel", "Based on an Anime", "Basketball",
    "Battle Academy", "Battle Competition", "Battle Through the Heavens", "BDSM", "Beast Companions",
    "Beast Master", "Beastkin", "Beasts", "Beautiful Couple", "Beautiful Female Lead",
    "Bestiality", "Betrayal", "Bickering Couple", "Biochip", "Bisexual Protagonist",
    "Black Belly", "Blackmail", "Blacksmith", "Bleach", "Blind Dates",
    "Blind Protagonist", "Blood Manipulation", "Bloodlines", "Body Swap", "Body Tempering",
    "Body-double", "Bodyguards", "Books", "Bookworm", "Boss-Subordinate Relationship",
    "Brainwashing", "Breast Fetish", "Broken Engagement", "Brother Complex", "Brotherhood",
    "Buddhism", "Bullying", "Business", "Business Management", "Businessmen",
    "Butlers", "Call of Cthulhu", "Calm Protagonist", "Campione!", "Cannibalism",
    "Card Games", "Carefree Protagonist", "Caring Protagonist", "Cautious Protagonist", "Celebrities",
    "CEO", "Chapters Reviews", "Character Development", "Character Growth", "Charismatic Protagonist",
    "Charlotte (anime)", "Charming Protagonist", "Chat Rooms", "Chatgroup", "Cheats",
    "Chefs", "Child Abuse", "Child Protagonist", "Childcare", "Childhood Friends",
    "Childhood Love", "Childhood Promise", "Childish Protagonist", "Chivalry of a Failed Knight", "Chuunibyou",
    "Clan Building", "Classic", "Clever Protagonist", "Clever Protagonist Cultivation", "Cliche",
    "Clingy Lover", "Clones", "Clubs", "Clumsy Love Interests", "Co-Workers",
    "Cohabitation", "Cold Love Interests", "Cold Protagonist", "Collection of Short Stories", "College or University",
    "Coma", "Comedic Undertone", "Coming of Age", "Complex Family Relationships", "Conditional Power",
    "Confident Protagonist", "Confinement", "Conflicting Loyalties", "Conspiracies", "Contemporary",
    "Contracts", "Cooking", "Corruption", "Cosmic Wars", "Cosplay",
    "Counter-Strike", "Couple Growth", "Court Official", "Cousins", "Cowardly Protagonist",
    "Crafting", "Crazy Protagonist", "Crime", "Criminals", "Cross-dressing",
    "Crossover", "Cruel Characters", "Cryostasis", "Cultivation", "Cunnilingus",
    "Cunning Protagonist", "Curious Protagonist", "Curses", "Cute Children", "Cute Protagonist",
    "Cute Story", "Cyberpunk", "Dancers", "DanMachi", "Dao Companion",
    "Dao Comprehension", "Daoism", "Dark", "Dark Fantasy", "Dark Souls",
    "DC", "DC Universe", "Dead Protagonist", "Death", "Death of Loved Ones",
    "Debts", "Delinquents", "Delusions", "Demi-Humans", "Demon Lord",
    "Demon Slayer", "Demonic Cultivation Technique", "Demons", "Dense Protagonist", "Depictions of Cruelty",
    "Depression", "Destiny", "Detective Conan", "Detectives", "Determined Protagonist",
    "Devils", "Devoted Love Interests", "Different Social Status", "Diplomacy", "Disabilities",
    "Discrimination", "Disfigurement", "Dishonest Protagonist", "Distrustful Protagonist", "Divination",
    "Divination Enlightenment", "Divine Protection", "Divorce", "Doctors", "Dolls or Puppets",
    "Dolls/Puppets", "Domestic Affairs", "Doting Love Interests", "Doting Older Siblings", "Doting Parents",
    "Douluo Dalu", "Dragon Ball", "Dragon Riders", "Dragon Slayers", "Dragons",
    "Dreams", "Drugs", "Druids", "Dungeon Master", "Dungeons",
    "Dwarfs", "Dystopia", "e-Sports", "Early Romance", "Earth Invasion",
    "Eastern Setting", "Easy Going Life", "Economics", "Egoist Protagonist", "Eidetic Memory",
    "Elderly Protagonist", "Elemental Magic", "Elementalists", "Elves", "Emotionally Weak Protagonist",
    "Empires", "Enemies", "Enemies Become Allies", "Enemies Become Lovers", "Engagement",
    "Engineer", "Enlightenment", "Entertainment", "Episodic", "Eunuch",
    "European Ambience", "Evil Gods", "Evil Organizations", "Evil Protagonist", "Evil Religions",
    "Evolution", "Exhibitionism", "Exorcism", "Eye Powers", "Face Slapping",
    "Fairies", "Fairy Tail", "Fallen Angels", "Fallen Nobility", "Fallout",
    "Fallout&#58; New Vegas", "Familial Love", "Familiars", "Family", "Family Business",
    "Family Conflict", "Famous Parents", "Famous Protagonist", "Fanaticism", "Fanfiction",
    "Fantasy Creatures", "Fantasy Magic", "Fantasy World", "Farming", "Fast Cultivation",
    "Fast Learner", "Fat Protagonist", "Fat to Fit", "Fate/Grand Order", "Fate/stay night",
    "Fated Lovers", "Fearless Protagonist", "Fellatio", "Female Lead", "Female Master",
    "Female Protagonist", "Female to Male", "Feng Shui", "Firearms", "First Contact",
    "First Love", "First-time Interc**rse", "First-time Intercourse", "Flashbacks", "Fleet Battles",
    "Folklore", "Food Shopkeeper", "Football", "Forced into a Relationship", "Forced Living Arrangements",
    "Forced Marriage", "Forgetful Protagonist", "Forging", "Former Hero", "Found Family",
    "Fourth Disaster", "Fourth Wall", "Fox Spirits", "Friends Become Enemies", "Friendship",
    "Frieren", "From the first POV", "Full Metal Alchemist", "Futanari", "Future Civilization",
    "Futuristic Setting", "Gacha", "Galge", "Gambling", "Game Elements",
    "Game of Thrones", "Game Ranking System", "GameLit", "Gamers", "Gaming/E-Sport",
    "Gandam", "Gangs", "Gate to Another World", "Genderless Protagonist", "Generals",
    "Genetic Modifications", "Genius Protagonist", "Genshin Impact", "Ghosts", "Gintama",
    "Girl's Love Subplot", "Girls Love", "Gladiators", "Glasses-wearing Love Interests", "Glasses-wearing Protagonist",
    "Goblins", "God Protagonist", "God-human Relationship", "Goddesses", "Godly Powers",
    "Gods", "Godzilla", "Golems", "Gore", "Gothic",
    "Grave Keepers", "Grimdark", "Grinding", "Guardian Relationship", "Guilds",
    "Gunfighters", "Hackers", "Half-human Protagonist", "Handjob", "Handsome Male Lead",
    "Hard Sci-fi", "Hard-Working Protagonist", "Harem", "Harem-seeking Protagonist", "Harry Potter",
    "Harsh Training", "Hated Protagonist", "Healers", "Healing", "Heartwarming",
    "Heaven", "Heavenly Tribulation", "Hell", "Helpful Protagonist", "Hentai",
    "Herbalist", "Heroes", "Heterochromia", "Hidden Abilities", "Hidden Gem",
    "Hidden Identity", "Hiding Identity", "Hiding True Abilities", "Hiding True Identity", "High Fantasy",
    "High School DxD", "Highschool of the Dead", "Hikikomori", "Hokage", "Hollywood",
    "Homunculus", "Honest Protagonist", "Hospital", "Hot-blooded Protagonist", "Human Experimentation",
    "Human Weapon", "Human-Nonhuman Relationship", "Humanoid Protagonist", "Hunter X Hunter", "Hunters",
    "Hypnotism", "Identity Crisis", "Imaginary Friend", "Immortals", "Imperial Harem",
    "Incest", "Incubus", "Indecisive Protagonist", "Industrialization", "Inferiority Complex",
    "Infinite Flow", "Inheritance", "Inscriptions", "Insects", "Interconnected Storylines",
    "Interdimensional Travel", "Introverted Protagonist", "Investigations", "Invisibility", "Is It Wrong to Try to Pick Up Girls in a Dungeon",
    "Isekai", "Jack of All Trades", "Jealousy", "Jiangshi", "Jobless Class",
    "JoJo's Bizarre Adventure", "Jujutsu Kaisen", "Kakashi", "Kanojo Okarishimasu", "Karma",
    "Kendo", "Kenichi&#58; The Mightiest Disciple", "Kidnappings", "Kind Love Interests", "Kingdom Building",
    "Kingdoms", "Kingdoms Knights", "Knights", "Knights Level System", "Kung Fu Panda",
    "Kuudere", "Lack of Common Sense", "Language Barrier", "Late Romance", "Lawyers",
    "Lazy Protagonist", "Leadership", "Legacies", "Legends", "Level System",
    "LGBTQA", "Library", "Life Extension System", "Limited Lifespan", "LitRPG",
    "Little Romance", "Livestreaming", "Living Alone", "Loli", "Lolicon",
    "Loneliness", "Loner Protagonist", "Long Separations", "Lord of Mysteries", "Lost Civilizations",
    "Lottery", "Love at First Sight", "Love Interest Falls in Love First", "Love Rivals", "Love Triangles",
    "Lovers Reunited", "Low Fantasy", "Low-key Protagonist", "Loyal Subordinates", "Lucky Protagonist",
    "Mage", "Magic", "Magic Academy", "Magic Beasts", "Magic Formations",
    "Magic Realism", "Magical Girls", "Magical Space", "Magical Technology", "Mahouka Koukou No Rettousei",
    "Maids", "Male Lead", "Male Protagonist", "Male to Female", "Male Yandere",
    "Maleficent", "Management", "Mangaka", "Manipulative Characters", "Manly Gay Couple",
    "Manton Effect", "Marriage", "Marriage of Convenience", "Martial Peak", "Martial Spirits",
    "Marvel", "Masochistic Characters", "Massacre", "Master-Disciple Relationship", "Master-Servant Relationship",
    "Masturbation", "Matriarchy", "Mature Protagonist", "Medical Knowledge", "Medieval",
    "Memory Manipulation", "Mercenaries", "Merchants", "Military", "Mind Break",
    "Mind Control", "Minecraft", "Mismatched Couple", "Mistaken Identity", "Misunderstandings",
    "MMORPG", "Mob Protagonist", "Models", "Modern Day", "Modern Fantasy",
    "Modern Knowledge", "Modern Time", "Modern World", "Money Grubber", "Monster Girls",
    "Monster Society", "Monster Tamer", "Monsters", "Movies", "Mpreg",
    "Multiple CP", "Multiple Identities", "Multiple Lead Characters", "Multiple Personalities", "Multiple POV",
    "Multiple Protagonists", "Multiple Realms", "Multiple Reincarnated Individuals", "Multiple Timelines", "Multiple Transported Individuals",
    "Multiverse", "Murders", "Music", "Mutants", "Mutated Creatures",
    "Mutations", "Mute Character", "My Hero Academia", "My Wife Is A Beautiful CEO", "Mysterious Family Background",
    "Mysterious Illness", "Mysterious Past", "Mystery Solving", "Mythical", "Mythical Beasts",
    "Mythology", "Mythos", "Naive Protagonist", "Narcissistic Protagonist", "Naruto",
    "Nationalism", "Near-Death Experience", "Necromancer", "Neet", "Netorare",
    "Netorase", "Netori", "Nightmares", "Ninjas", "Nobles",
    "Non-Human lead", "Non-human Protagonist", "Non-humanoid Protagonist", "Non-linear Storytelling", "Not Cheats",
    "Not Harem", "Not Netorare", "Not Netori", "Not Pairing", "Not Romance",
    "Not Yaoi", "Not Yuri", "NPC", "Nudity", "Nurses",
    "Obsessive Love", "Office Romance", "Older Love Interests", "Omegaverse", "One Piece",
    "One-Punch Man", "Oneshot", "Online Romance", "Onmyouji", "Orcs",
    "Organized Crime", "Orgy", "Orphans", "Otaku", "Otome Game",
    "Outcasts", "Outdoor Intercourse", "Outer Space", "Overlord", "Overpowered Protagonist",
    "Overprotective Siblings", "Pacifist Protagonist", "Paizuri", "Parallel Worlds", "Parasites",
    "Parent Complex", "Parody", "Part-Time Job", "Past Plays a Big Role", "Past Trauma",
    "Persistent Love Interests", "Personality Changes", "Perverted Protagonist", "Pets", "Pharmacist",
    "Philosophical", "Phobias", "Phoenixes", "Photography", "Pill Based Cultivation",
    "Pill Concocting", "Pilots", "Pirates", "Planets", "Playboys",
    "Playful Protagonist", "Poetry", "Poisons", "Pokemon", "Police",
    "Polite Protagonist", "Political Systems", "Politics", "Polyandry", "Polygamy",
    "Poor Protagonist", "Poor to Rich", "Popular Love Interests", "Portal Fantasy", "Possession",
    "Possessive Characters", "Post-apocalyptic", "Power Couple", "Power Struggle", "Pragmatic Protagonist",
    "Precognition", "Pregnancy", "Pretend Lovers", "Previous Life", "Previous Life Talent",
    "Priestesses", "Priests", "Prison", "Proactive Protagonist", "Programmer",
    "Progression", "Progression Fantasy", "Prophecies", "Prostit**es", "Prostitutes",
    "Protagonist Falls in Love First", "Protagonist Loyal to Love Interest", "Protagonist NPC", "Protagonist Strong from the Start", "Protagonist with Multiple Bodies",
    "Pseudo Holographic Game", "Pseudo Religions", "Psychic Powers", "Psychopaths", "PUBG",
    "Puppeteers", "Quick Transmigration", "Quiet Characters", "Quirky Characters", "R-15",
    "R-18", "Race Change", "Races", "Racism", "Raids",
    "Rank System", "Rape", "Rape Victim Becomes Lover", "Reader Interactive", "RealRPG",
    "Rebellion", "Rebirth", "Record of Ragnarok", "Reincarnated as a Monster", "Reincarnated as an Object",
    "Reincarnated in a Game World", "Reincarnated in Another World", "Reincarnation", "Religions", "Reluctant Protagonist",
    "Reporters", "Resident Evil", "Resolute Protagonist", "Restaurant", "Resurrection",
    "Return of the Dragon King", "Returning from Another World", "Revenge", "Reverse Harem", "Reverse Rape",
    "Reversible Couple", "Rich Protagonist", "Rich to Poor", "Righteous Protagonist", "Rivalry",
    "Romance", "Romantic Subplot", "Roommates", "Royalty", "RPG",
    "Ruling Class", "Ruthless Protagonist", "RWBY", "S*aves", "Sadistic Characters",
    "Saints", "Salaryman", "Samurai", "Satire", "Saving the World",
    "Schemes And Conspiracies", "Scheming", "Scheming Protagonist", "Schizophrenia", "Sci-Fantasy",
    "Scientists", "SCP", "Sculptors", "Sealed Power", "Second Chance",
    "Secret Crush", "Secret Identity", "Secret Organizations", "Secret Relationship", "Secretive Protagonist",
    "Secrets", "Sect Development", "Sects", "Seduction", "Seeing Things Other Humans Can't",
    "Selfish Protagonist", "Selfless Protagonist", "Seme Protagonist", "Senpai-Kouhai Relationship", "Sentient Objects",
    "Sentimental Protagonist", "Serial Killers", "Servants", "Seven Deadly Sins", "Seven Virtues",
    "Sex Friends", "Sex Slaves", "Sexual Abuse", "Sexual Cultivation Technique", "Shameless Protagonist",
    "Shapeshifters", "Sharing A Body", "Sharp-tongued Characters", "Shield User", "Shikigami",
    "Shinmai Mao no Tastement", "Short Story", "Shota", "Shotacon", "Shoujo-Ai Subplot",
    "Shounen-Ai Subplot", "Showbiz", "Shy Characters", "Sibling Rivalry", "Sibling's Care",
    "Siblings", "Siblings Not Related by Blood", "Sickly Characters", "Sign Language", "Simulation",
    "Singers", "Single Parent", "Sister Complex", "Skill Assimilation", "Skill Books",
    "Skill Creation", "Skyrim", "Slave Harem", "Slave Protagonist", "Slaves",
    "Sleeping", "Sleeping Beauty", "Slow Cultivation", "Slow Growth at Start", "Slow Romance",
    "Smart Couple", "Social Outcasts", "Soft Sci-fi", "Soldiers", "Solo Leveling",
    "Soul Power", "Souls", "Sound Magic", "Space", "Space Opera",
    "Spaceship", "Spatial Manipulation", "Spear Wielder", "Special Abilities", "Spies",
    "Spirit Advisor", "Spirit Users", "Spirits", "Sports Basketball", "Stalkers",
    "Star Trek", "Star Wars", "Steampunk", "Stockholm Syndrome", "Stoic Characters",
    "Store Owner", "Straight Uke", "Strategic Battles", "Strategist", "Strategy",
    "Strength-based Social Hierarchy", "Strong Lead", "Strong Love Interests", "Strong to Stronger", "Stubborn Protagonist",
    "Student Council", "Student-Teacher Relationship", "Subtle Romance", "Succubus", "Sudden Strength Gain",
    "Sudden Wealth", "Suicides", "Summoned Hero", "Summoning Magic", "Super Heroes",
    "Superpowers", "Survival", "Survival Game", "Sword And Magic", "Sword Wielder",
    "System", "System Administration", "System Administrator", "Talent", "Talent Prophecies",
    "Tales of\194\160Demons and Gods", "Teachers", "Teamwork", "Technological Gap", "Tentacles",
    "Terminal Illness", "Territory Management", "Terrorists", "The Asterisk War", "The Devil Is a Part-Timer",
    "The Gamer", "The Modern world", "The Pet Girl of Sakurasou", "The Witcher", "The Wizard of Oz",
    "Thieves", "Threesome", "Thriller", "Time Loop", "Time Manipulation",
    "Time Paradox", "Time Skip", "Time Travel", "Timid Protagonist", "Titans",
    "Tokyo Ghoul", "Tomboyish Female Lead", "Torture", "Tower Climbing", "Toys",
    "Tragic Past", "Transformation Ability", "Transgender", "Transmigration", "Transplanted Memories",
    "Transported into a Game World", "Transported Modern Structure", "Transported to Another World", "Trap", "Travel Between Worlds",
    "Tree Protagonist", "Tribal Society", "Trickster", "Trolls", "Tsundere",
    "Twins", "Twisted Personality", "Type-Moon", "Ugly Protagonist", "Ugly to Beautiful",
    "Unconditional Love", "Undead", "Underestimated Protagonist", "Unique Cultivation Technique", "Unique Weapon User",
    "Unique Weapons", "Unlimited Flow", "Unlucky Protagonist", "Unreliable Narrator", "Unrequited Love",
    "Urban", "Urban Fantasy", "Urban Life", "Valkyries", "Vampires",
    "Villain", "Villainess Noble Girls", "Virtual Reality", "Vocaloid", "Voice Actors",
    "Voyeurism", "War Records", "Warcraft", "Warhammer", "Warhammer 40K",
    "Warlock of The Magus World", "Wars", "Weak Protagonist", "Weak to Strong", "Wealthy Characters",
    "Webnovel Spirity Awards", "Werebeasts", "Westernization", "Wishes", "Witches",
    "Wizards", "World Building", "World Hopping", "World Invasion", "World Travel",
    "World Tree", "Writers", "X-men", "Yandere", "Youkai",
    "Younger Brothers", "Younger Love Interests", "Younger Sisters", "Zombies",
}

local function optionList(values, labels)
    local out = {}
    for _, v in ipairs(values) do
        table.insert(out, { value = v, label = (labels and labels[v]) or v })
    end
    return out
end

function getFilterList()
    return {
        {
            type         = "select",
            key          = "sort",
            label        = "Sort results",
            defaultValue = DEFAULT_SORT,
            options = {
                { value = "date;desc",        label = "New novels"                   },
                { value = "editdate;desc",    label = "New modified"                 },
                { value = "rating",           label = "Rating"                       },
                { value = "rating_only;desc", label = "Rating: score only"           },
                { value = "title;asc",        label = "Title (A-Z)"                  },
                { value = "date;asc",         label = "Old novels"                   },
                { value = "news_read;desc",   label = "Views: most → least"          },
                { value = "news_read;asc",    label = "Views: least → most"          },
                { value = "comm_num;desc",    label = "Comments: more → less"        },
                { value = "comm_num;asc",     label = "Comments: less → more"        },
                { value = "d.chap-num;desc",  label = "Chapters: more → less"        },
                { value = "d.chap-num;asc",   label = "Chapters: less → more"        },
                { value = "d.year;desc",      label = "Year: new → old"              },
                { value = "d.year;asc",       label = "Year: old → new"              },
            }
        },
        { type = "text", key = "title", label = "Novel title must contain", defaultValue = "" },
        {
            type    = "tristate",
            key     = "genre",
            label   = "Genres",
            options = optionList(GENRES)
        },
        {
            type  = "tristate",
            key   = "languages",
            label = "Original language",
            options = {
                { value = "Chinese",  label = "Chinese"  },
                { value = "Korean",   label = "Korean"   },
                { value = "English",  label = "English"  },
                { value = "Japanese", label = "Japanese" },
            }
        },
        {
            type         = "select",
            key          = "status_end",
            label        = "Status in original",
            defaultValue = "",
            options = {
                { value = "",          label = "Any"       },
                { value = "Ongoing",   label = "Ongoing"   },
                { value = "Completed", label = "Completed" },
                { value = "Hiatus",    label = "Hiatus"    },
                { value = "Dropped",   label = "Dropped"   },
            }
        },
        {
            type         = "select",
            key          = "status_trs",
            label        = "Translation status",
            defaultValue = "",
            options = {
                { value = "",          label = "Any"       },
                { value = "Active",    label = "Active"    },
                { value = "Completed", label = "Completed" },
                { value = "Unknown",   label = "Unknown"   },
                { value = "Break",     label = "Break"     },
            }
        },
        { type = "text", key = "chap_min", label = "Minimum chapters",     defaultValue = "" },
        { type = "text", key = "chap_max", label = "Maximum chapters",     defaultValue = "" },
        { type = "text", key = "year_min", label = "Year of release from", defaultValue = "" },
        { type = "text", key = "year_max", label = "Year of release up to", defaultValue = "" },
        { type = "switch", key = "only_tl",    label = "Only TL (human translation)", defaultValue = false },
        { type = "switch", key = "mtl_files",  label = "MTL files",                    defaultValue = false },
        { type = "switch", key = "mtl_reader", label = "MTL reader",                   defaultValue = false },
        {
            type    = "tristate",
            key     = "events",
            label   = "Tags",
            options = optionList(TAGS, TAG_LABELS)
        },
    }
end

function getCatalogFiltered(index, filters)
    local page = LIB("catalog").nextIndex(index)

    local function num(key)
        local v = string_trim(tostring(filters[key] or ""))
        if v:match("^%d+$") then return v end
        return ""
    end
    local function flag(key)
        return (filters[key] == "true") and "1" or ""
    end
    local function pick(key)
        local v = string_trim(tostring(filters[key] or ""))
        if v:match("^[%w%-]+$") then return v end
        return ""
    end

    local title = string_trim(tostring(filters["title"] or ""))

    -- Alphabetical key order, same as the site URLs
    local specs = {
        { "b.languages",  csv(filters["languages_included"]) },
        { "f.chap-num",   num("chap_min") },
        { "f.year",       num("year_min") },
        { "g.mtl-files",  flag("mtl_files") },
        { "g.mtl_reader", flag("mtl_reader") },
        { "g.translater", flag("only_tl") },
        { "l.title",      title ~= "" and enc(title) or "" },
        { "n.events",     csv(filters["events_included"]) },
        { "n.genre",      csv(filters["genre_included"]) },
        { "status-end",   pick("status_end") },
        { "status-trs",   pick("status_trs") },
        { "t.chap-num",   num("chap_max") },
        { "t.year",       num("year_max") },
        { "v.events",     csv(filters["events_excluded"]) },
        { "v.genre",      csv(filters["genre_excluded"]) },
        { "v.languages",  csv(filters["languages_excluded"]) },
    }

    beginCall()
    local url = buildFilterUrl(specs, filters["sort"] or DEFAULT_SORT, page)
    local res = fetchList(url, parseArticles)
    finishCall()
    return res
end
