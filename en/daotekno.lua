-- ============================================================================
--  DaoTekno  ·  https://daotekno.com
--  Web novels translated into English, read as plain text.
--
--  Site map (Django pages; everything is server-rendered HTML):
--    /?page=N              index of every novel (50 per page)
--    /?q=<text>            search over the whole index (same cards as the index)
--    /series/<slug>/       book page: chapter boxes, 200 per page, newest first (?page=N)
--    /series/<slug>/<n>/   chapter page; the text is a run of <p> inside <div id="novel-content">
--
--  The site shows no cover, author or synopsis: a book only has a title and its chapter list.
-- ============================================================================

-- v1.0.0: first version, written from captures of the site (index, search, page of a
--   467-chapter novel and one chapter).
--   * Catalog: the site index, 50 novels per page.
--   * Search: the site's own (/?q=...).
--   * Chapter list: the book page splits them into pages of 200, newest to oldest; the
--     plugin walks every page and returns the list oldest to newest. Chapters marked
--     as locked are left out (they have no address to open).
--   * Text: the <p> of #novel-content. The promo block ("Join Discord"), the repeated title
--     at the top ("Episode 78") and lines advertising the site are removed.

-- ── Metadata ─────────────────────────────────────────────────────────────────
id           = "daotekno"
name         = "DaoTekno"
version      = "1.0.0"
baseUrl      = "https://daotekno.com/"
language     = "en"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/daotekno.png"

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

-- The chapter pages are served to mobile clients only (a desktop request gets
-- a "Mobile Only Content" notice), so the plugin's source requests use a
-- mobile User-Agent.
function getUserAgentPreset()
    return "Chrome Mobile"
end

local SITE = "DaoTekno"

-- A book page lists 200 chapters; a book of 40 000 chapters would be 200 pages. Only a guard
-- against a page that never stops pointing to a next one.
local MAX_LIST_PAGES = 250

local function root()
    return (baseUrl:gsub("/+$", ""))
end

local function absUrl(href)
    return LIB("urls").absUrl(root(), href)
end

-- Engine global url_encode delegates to the shared catalog lib.
local function url_encode(s)
    return LIB("catalog").urlEncode(s)
end

-- "my-fiancee-is-the-young-heavenly-demon" -> "My Fiancee Is The Young Heavenly Demon". Only used
-- when a card has no title text. Only a-z bytes are touched, so UTF-8 text is never altered.
local function slugTitle(url)
    local slug = string.match(url or "", "/series/([^/?#]+)") or ""
    slug = string.gsub(slug, "[%-_]+", " ")
    return (string.gsub(slug, "%f[%w]%l", string.upper))
end

-- 467 -> "467", 12.5 -> "12.5"
local function numText(n)
    if n == math.floor(n) then return string.format("%d", n) end
    return tostring(n)
end

-- ── Errors ───────────────────────────────────────────────────────────────────

-- A page that loaded but is not the expected one: a plain notice with the address, so the
-- person can see what the site shows.
local function reportBadPage(url, what)
    if not show_error then return end
    show_error(SITE, "The " .. what .. " page does not contain the expected content. Open it in the built-in browser to see what the site shows.", url)
    return nil
end

-- GET that logs its own failure (book page, chapter list). Returns the body or nil.
local function fetch(url)
    local r = http_get(url)
    if r and r.success and r.body and r.body ~= "" then return r.body, r end
    log_error("daotekno: request failed for " .. url)
    return nil, r
end

-- GET for lists and searches: it does NOT report. An empty page after a failed request is turned
-- by the app into its own network error, which it handles and retries; a show_error here would
-- replace that.
local function quietFetch(url)
    local r = http_get(url)
    if r and r.success and r.body and r.body ~= "" then return r.body, r end
    return nil, r
end

-- GET of the later pages of a long chapter list: one more try after a short wait when the failure
-- can be passing (too many requests, a server error, the network). Logs when it gives up.
local function fetchRetry(url)
    local r = http_get(url)
    if r and r.success and r.body and r.body ~= "" then return r.body, r end
    local code = type(r) == "table" and tonumber(r.code) or nil
    local passing = code == nil or code <= 0 or code == 429 or code >= 500
    if passing and sleep then
        sleep(2000)
        r = http_get(url)
        if r and r.success and r.body and r.body ~= "" then return r.body, r end
    end
    log_error("daotekno: request failed for " .. url)
    return nil, r
end

-- ── Catalog and search ───────────────────────────────────────────────────────

-- "1 / 10" in <span class="btn-pagi active"> -> 1, 10 (nil when the page has no such block).
local function shownPage(body)
    local el = html_select_first(body, ".pagination .active")
    if not el then return nil, nil end
    local cur, total = string.match(el.text or "", "(%d+)%s*/%s*(%d+)")
    return tonumber(cur), tonumber(total)
end

-- Is there a "Next »" link? (index: a.btn-pagi, book page: a.btn-page)
local function hasNextLink(body)
    for _, a in ipairs(html_select(body, ".pagination a")) do
        local t = a.text or ""
        if string.find(string.lower(t), "next", 1, true) or string.find(t, "\194\187", 1, true) then
            return true, a:attr("href")
        end
    end
    return false, nil
end

-- <a class="novel-card novel-item" href="/series/<slug>/"><span class="novel-title">...</span>...</a>
local function cardsOf(body)
    local items, seen = {}, {}
    local cards = html_select(body, "#allNovels a.novel-card")
    if #cards == 0 then cards = html_select(body, "a.novel-card") end
    for _, a in ipairs(cards) do
        local href = a:attr("href")
        if href ~= "" and string.find(href, "/series/", 1, true) then
            local url = absUrl(href)
            if not seen[url] then
                seen[url] = true
                local t = a:select(".novel-title")[1]
                local title = t and string_clean(t.text) or ""
                if title == "" then title = slugTitle(url) end
                items[#items + 1] = { title = title, url = url }
            end
        end
    end
    return items
end

local function listPage(url, page)
    local body = quietFetch(url)
    if not body then return { items = {}, hasNext = false } end

    -- A page number past the end can come back as the last page, which would repeat titles for
    -- ever. When the page says which one it shows and it is not the one asked for, there is nothing
    -- more.
    local cur, total = shownPage(body)
    if cur and cur ~= page then return { items = {}, hasNext = false } end

    local items = cardsOf(body)
    if #items == 0 then
        if page == 1 then log_error("daotekno: no novel cards in " .. url) end
        return { items = {}, hasNext = false }
    end
    local nextLink = hasNextLink(body)
    local hasNext = nextLink or (cur ~= nil and total ~= nil and cur < total)
    return { items = items, hasNext = hasNext and true or false }
end

function getCatalogList(index)
    local page = (tonumber(index) or 0) + 1
    return listPage(root() .. "/?page=" .. string.format("%d", page), page)
end

function getCatalogSearch(index, query)
    local page = (tonumber(index) or 0) + 1
    local q = string_trim(query or "")
    if q == "" then return getCatalogList(index) end
    local url = root() .. "/?q=" .. url_encode(q)
    if page > 1 then url = url .. "&page=" .. string.format("%d", page) end
    return listPage(url, page)
end

-- ── Book page ────────────────────────────────────────────────────────────────

-- Address of the book without query or fragment, always ending in "/" (the site's own form).
local function bookBase(url)
    local u = string.match(url or "", "^([^?#]*)") or url or ""
    if not string.find(u, "/$") then u = u .. "/" end
    return u
end

-- The chapter boxes of one page of a book, in the order the page lists them (newest first).
-- Returns the usable rows, a signature of the page (first box, last box, how many) that tells a
-- page served twice from a new one, and how many boxes the page has.
--
-- A chapter is numbered like its box says: "467", but also "387(1)" (a chapter published in
-- parts), so the number kept for ordering is the leading one. A box of a locked chapter has no
-- address to open and is left out.
local function rowsOf(body)
    local rows = {}
    local els = html_select(body, "#allChaptersGrid .chapter-box")
    if #els == 0 then els = html_select(body, ".chapter-box") end
    local first, last = "", ""
    for i, a in ipairs(els) do
        local href = string_trim(a:attr("href"))
        local cls = a:attr("class")
        local ch = string_trim(a:attr("data-ch"))
        local label = string_clean(a.text or "")
        local shown = ch ~= "" and ch or label
        if i == 1 then first = shown end
        last = shown
        if href ~= "" and not string.find(href, "^#") and not string.find(href, "^javascript")
            and not string.find(cls, "locked", 1, true) then
            local title
            if string.find(shown, "^%d") then
                title = "Chapter " .. shown
            elseif shown ~= "" then
                title = shown
            else
                title = "Chapter"
            end
            rows[#rows + 1] = {
                n = tonumber(string.match(shown, "^(%d+%.?%d*)")),
                title = title,
                url = absUrl(href),
            }
        end
    end
    return rows, first .. "|" .. last .. "|" .. string.format("%d", #els), #els
end

function getBookTitle(bookUrl)
    local base = bookBase(bookUrl)
    local body = fetch(base)
    if not body then return nil end
    -- A stray page can carry headings and a title of its own, so the page has to look like a book
    -- page (the site's name in <title>, or the chapter grid) before anything is read.
    if string.find(body, "Reading Page", 1, true) or html_select_first(body, ".chapter-grid") then
        local el = html_select_first(body, "h1")
        local title = el and string_clean(el.text) or ""
        if title == "" then
            -- "<title>Name Chapters | Reading Page</title>"
            local t = html_select_first(body, "title")
            title = t and string_clean(t.text) or ""
            title = string_clean((string.gsub(title, "%s*Chapters%s*|.*$", "")))
        end
        if title ~= "" then return title end
    end
    -- The page loaded but is not a book page (an error page, a redirect...).
    reportBadPage(base, "book")
    return nil
end

-- The site shows no cover image anywhere (neither the book page nor the index has an image or
-- og:image), so there is no URL to return.
function getBookCoverImageUrl(bookUrl)
    return nil
end

-- The site gives no synopsis or description; return an empty string so the app treats it as
-- "no description".
function getBookDescription(bookUrl)
    return ""
end

-- The site gives nothing else about a book; the newest chapter it lists is a useful hint.
function getBookExtras(bookUrl)
    local body = quietFetch(bookBase(bookUrl))
    if not body then return nil end
    local newest
    for _, row in ipairs(rowsOf(body)) do
        if row.n and (not newest or row.n > newest) then newest = row.n end
    end
    if not newest then return nil end
    return { ["Latest chapter"] = numText(newest) }
end

-- ── Chapter list ─────────────────────────────────────────────────────────────

-- Adds the rows of a page that are not in the list yet; returns how many were new.
local function addRows(all, seen, rows)
    local added = 0
    for _, row in ipairs(rows) do
        if not seen[row.url] then
            seen[row.url] = true
            row.i = #all + 1
            all[#all + 1] = row
            added = added + 1
        end
    end
    return added
end

-- Oldest first, whatever the page order. The pages list newest first, so when a row has no number
-- the order the rows were read in is simply reversed.
local function oldestFirst(all)
    local numbered = true
    for _, row in ipairs(all) do
        if not row.n then numbered = false end
    end
    local out = {}
    if numbered then
        table.sort(all, function(a, b)
            if a.n ~= b.n then return a.n < b.n end
            return a.i > b.i
        end)
        out = all
    else
        for i = #all, 1, -1 do out[#out + 1] = all[i] end
    end
    local chapters = {}
    for _, row in ipairs(out) do
        chapters[#chapters + 1] = { title = row.title, url = row.url }
    end
    return chapters
end

-- Number of the page a "Next »" link points to (nil when the page has none).
local function nextPageNumber(body, page)
    local has, href = hasNextLink(body)
    if not has then return nil end
    local n = tonumber(string.match(href or "", "page=(%d+)"))
    if n and n > page then return n end
    return page + 1
end

-- Direct requests on purpose: both functions below must see the live pages, never a cached copy.
function getChapterList(bookUrl)
    local base = bookBase(bookUrl)
    local body = fetch(base)
    if not body then
        log_error("daotekno: could not load chapter list for " .. base)
        return nil
    end

    local all, seen = {}, {}
    local page, lastSig = 1, nil
    while true do
        local rows, sig, boxes = rowsOf(body)
        addRows(all, seen, rows)
        local nextN = nextPageNumber(body, page)
        -- No next page, an empty page, or the same page served again: the list is complete.
        if not nextN or boxes == 0 or sig == lastSig then break end
        lastSig = sig
        if nextN > MAX_LIST_PAGES then
            log_error("daotekno: chapter list stopped at page " .. string.format("%d", page) .. " for " .. base)
            break
        end
        page = nextN
        local more = fetchRetry(base .. "?page=" .. string.format("%d", page))
        if not more then
            -- Returning the pages read so far would make the app store the book as if it had no
            -- more chapters; the reason has already been logged.
            log_error("daotekno: page " .. string.format("%d", page) .. " of the chapter list failed for " .. base)
            return nil
        end
        body = more
    end

    -- An empty list is almost always an odd answer (an error page): returning it could make the
    -- app store the book as "no chapters".
    if #all == 0 then
        log_error("daotekno: 0 chapters in " .. base)
        reportBadPage(base, "chapter list")
        return nil
    end
    return oldestFirst(all)
end

-- Cheap probe the app compares with the one it stored to decide whether the list must be fetched
-- again. The first page holds the newest chapters, so it is enough.
function getChapterListHash(bookUrl)
    local r = http_get(bookUrl and bookBase(bookUrl) or "")
    if not r or not r.success or not r.body or r.body == "" then return nil end
    local rows = rowsOf(r.body)
    if #rows == 0 then return nil end
    local newest = rows[1]
    for _, row in ipairs(rows) do
        if row.n and (not newest.n or row.n > newest.n) then newest = row end
    end
    return string.format("%d", #rows) .. ":" .. newest.url
end

-- ── Chapter text ─────────────────────────────────────────────────────────────

-- "Episode 78", "Chapter 78", "Ch. 78": the heading the app already shows as the chapter title.
local function isNumberHeading(line)
    local low = string.lower(string_clean(line))
    return string.match(low, "^episode%s*%d+[%.%d]*$") ~= nil
        or string.match(low, "^chapter%s*%d+[%.%d]*$") ~= nil
        or string.match(low, "^ep%.?%s*%d+[%.%d]*$") ~= nil
        or string.match(low, "^ch%.?%s*%d+[%.%d]*$") ~= nil
end

local function cleanText(text)
    if not text or text == "" then return "" end
    text = string_normalize(text)
    -- Whole lines that advertise the site (its own domain, or the one the user configured as a
    -- mirror) are watermarks, not story text.
    local mirror = baseUrl:gsub("https?://", ""):gsub("^www%.", ""):gsub("/.*$", "")
    mirror = string.gsub(mirror, "%.", "\\.")
    text = regex_replace(text, "(?im)^[^\\n\\r]*(?:daotekno\\.com|daotranslate\\.com|" .. mirror .. ")[^\\n\\r]*(?:(?:\\r?\\n){1,2}|$)", "")

    -- Repeated number headings at the very top ("Episode 78" twice).
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
    local i, dropped = 1, 0
    while i <= #lines and dropped < 4 do
        local l = string_trim(lines[i])
        if l == "" then
            i = i + 1
        elseif isNumberHeading(l) then
            i = i + 1
            dropped = dropped + 1
        else
            break
        end
    end
    text = table.concat(lines, "\n", i)
    return string_trim(text)
end

-- The page loaded but holds no chapter text: say why as well as the page allows.
local function reportMissingText(html, url)
    if not show_error then return end
    local visible = string.lower(html_text(html_remove(html, "style", "script", "noscript")) or "")
    if string.find(visible, "locked", 1, true) or string.find(visible, "terkunci", 1, true) then
        show_error(SITE, "The site marks this chapter as locked: it has to be unlocked on the website.", url)
        return nil
    end
    show_error(SITE, "The chapter page does not contain the text. Open it in the built-in browser to see what the site shows.", url)
    return nil
end

-- <div id="novel-content"><p>...</p><p>...</p><div class="promo">Join Discord</div></div>
function getChapterText(html, url)
    html = html or ""
    local box = html_select_first(html, "#novel-content")
    if not box then
        reportMissingText(html, url)
        return ""
    end
    -- Only the story paragraphs: the box also carries a promotional block.
    local inner = html_remove(box.html, "div", "script", "style", "noscript", "iframe", "ins")
    local text = cleanText(html_text(inner) or "")
    if text == "" then reportMissingText(html, url) end
    return text
end
