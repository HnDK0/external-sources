id       = "baozimh"
name     = "包子漫畫 (Baozi Manga)"
version  = "1.0.0"
baseUrl  = "https://www.twmanga.com"
language = "zh"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/baozimh.png"
content_type = "manga"

-- 包子漫畫 (Baozi Manga) — Chinese (traditional) manga aggregator.
-- Mirror: www.twmanga.com serves the same catalogue as www.baozimh.com /
-- tw.baozimh.com, which sit behind Cloudflare + a custom gatekeeper challenge;
-- twmanga.com answers the listing API and all pages without it.
--
-- Chapters are image pages: getPageList returns the ordered page-image URLs.
-- The reader lists them on s1/s2/s3.bzcdn.net, which 302 to a per-comic edge
-- host; the site's own static host static-tw.baozimh.com serves the same
-- /scomic/<path> as a direct 200, so only the host is normalized for reliable
-- loading. getChapterText stays as the legacy fallback for builds without
-- page-list support.
--
-- Evidence (live, 2026-11-28):
--   /api/bzmhq/amp_comic_list?type=all&region=all&filter=*&page=1&limit=36&language=tw
--     -> {next, items:[{comic_id, name, topic_img, type_names, region, ...}]};
--        page past the end -> {items:[], next:null}
--   /comic/<comic_id> -> h1.comics-detail__title, .comics-detail__author,
--     p.comics-detail__desc, og:novel:* meta; chapters in #chapter-items (first
--     24) + #chapters_other_list (the rest), both a.comics-chapters__item with
--     href /user/page_direct?comic_id=..&section_slot=S&chapter_slot=C, ascending
--   /comic/chapter/<comic_id>/<S>_<C>.html -> amp-state JSON {"url": "https://s1.bzcdn.net/scomic/.."}
--   /search?q=<kw>&page=N -> .classify-items .comics-card
--   covers: https://static-tw.baozimh.com/cover/<topic_img> (no Referer needed)
--
-- Filter vocabularies read from /classify links (type/region/state/filter).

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

local COVER_HOST = "https://static-tw.baozimh.com/cover/"

-- =====================================================================
-- Filter vocabularies (Chinese label + English in brackets)
-- =====================================================================

local FILTERS = {
    { key = "genre", label = "題材 (Genre)", default = "all", options = {
        { value = "all",      label = "全部 (All)" },
        { value = "lianai",   label = "戀愛 (Romance)" },
        { value = "chunai",   label = "純愛 (Pure Love)" },
        { value = "gufeng",   label = "古風 (Historical)" },
        { value = "yineng",   label = "異能 (Superpower)" },
        { value = "xuanyi",   label = "懸疑 (Suspense)" },
        { value = "juqing",   label = "劇情 (Drama)" },
        { value = "kehuan",   label = "科幻 (Sci-Fi)" },
        { value = "qihuan",   label = "奇幻 (Fantasy)" },
        { value = "xuanhuan", label = "玄幻 (Xuanhuan)" },
        { value = "chuanyue", label = "穿越 (Time Travel)" },
        { value = "mouxian",  label = "冒險 (Adventure)" },
        { value = "tuili",    label = "推理 (Mystery)" },
        { value = "wuxia",    label = "武俠 (Wuxia)" },
        { value = "gedou",    label = "格鬥 (Fighting)" },
        { value = "zhanzheng", label = "戰爭 (War)" },
        { value = "rexie",    label = "熱血 (Hot-blooded)" },
        { value = "gaoxiao",  label = "搞笑 (Comedy)" },
        { value = "danuzhu",  label = "大女主 (Strong Female Lead)" },
        { value = "dushi",    label = "都市 (Urban)" },
        { value = "zongcai",  label = "總裁 (CEO)" },
        { value = "hougong",  label = "後宮 (Harem)" },
        { value = "richang",  label = "日常 (Slice of Life)" },
        { value = "hanman",   label = "韓漫 (Manhwa)" },
        { value = "shaonian", label = "少年 (Shounen)" },
        { value = "qita",     label = "其它 (Other)" },
    } },
    { key = "region", label = "地區 (Region)", default = "all", options = {
        { value = "all", label = "全部 (All)" },
        { value = "cn",  label = "國漫 (Chinese)" },
        { value = "jp",  label = "日本 (Japanese)" },
        { value = "kr",  label = "韓國 (Korean)" },
        { value = "en",  label = "歐美 (Western)" },
    } },
    { key = "state", label = "狀態 (Status)", default = "all", options = {
        { value = "all",    label = "全部 (All)" },
        { value = "serial", label = "連載中 (Ongoing)" },
        { value = "pub",    label = "已完結 (Completed)" },
    } },
    { key = "letter", label = "字母 (First Letter)", default = "*", options = {
        { value = "*",    label = "全部 (All)" },
        { value = "ABCD", label = "A-D" },
        { value = "EFGH", label = "E-H" },
        { value = "IJKL", label = "I-L" },
        { value = "MNOP", label = "M-P" },
        { value = "QRST", label = "Q-T" },
        { value = "UVW",  label = "U-W" },
        { value = "XYZ",  label = "X-Z" },
        { value = "0-9",  label = "0-9" },
    } },
}

function getFilterList()
    local out = {}
    for _, f in ipairs(FILTERS) do
        table.insert(out, {
            type = "select", key = f.key, label = f.label,
            defaultValue = f.default, options = f.options,
        })
    end
    return out
end

-- =====================================================================
-- Catalogue (JSON API)
-- =====================================================================

local function fetchListing(index, typ, region, state, letter)
    local page = (index or 0) + 1
    local url = baseUrl .. "/api/bzmhq/amp_comic_list"
        .. "?type=" .. typ
        .. "&region=" .. region
        .. "&state=" .. state
        .. "&filter=" .. letter
        .. "&page=" .. page
        .. "&limit=36&language=tw"

    local r = http_get(url)
    if not r.success then return { items = {}, hasNext = false } end

    local data = json_parse(r.body)
    local items = {}
    for _, it in ipairs((data and data.items) or {}) do
        if it.comic_id and it.comic_id ~= "" then
            table.insert(items, {
                title = it.name or it.comic_id,
                url   = baseUrl .. "/comic/" .. it.comic_id,
                cover = COVER_HOST .. (it.topic_img or ""),
            })
        end
    end
    return { items = items, hasNext = #items > 0 }
end

function getCatalogList(index)
    return fetchListing(index, "all", "all", "all", "*")
end

function getCatalogFiltered(index, filters)
    local function pick(key, default)
        local v = filters and filters[key]
        if v == nil or v == "" then return default end
        return tostring(v)
    end
    return fetchListing(index, pick("genre", "all"), pick("region", "all"),
        pick("state", "all"), pick("letter", "*"))
end

-- =====================================================================
-- Search (HTML)
-- =====================================================================

local function parseCards(body)
    local items, seen = {}, {}
    for _, card in ipairs(html_select(body, ".classify-items .comics-card")) do
        local a = html_select_first(card, "a")
        if a then
            local url = absUrl(a.href or "")
            if url ~= "" and not seen[url] then
                seen[url] = true
                local title = a:attr("title") or ""
                if title == "" then
                    local h3 = html_select_first(card, ".comics-card__title h3")
                    if h3 then title = string_trim(h3.text) end
                end
                local cover = ""
                local img = html_select_first(card, "amp-img[src]:not([src*='default_cover'])")
                if img then cover = img.src or "" end
                table.insert(items, { title = title, url = url, cover = cover })
            end
        end
    end
    return items
end

function getCatalogSearch(index, query)
    local url = baseUrl .. "/search?q=" .. LIB("catalog").urlEncode(query)
        .. "&page=" .. ((index or 0) + 1)
    local r = http_get(url)
    if not r.success then return { items = {}, hasNext = false } end
    local items = parseCards(r.body)
    return { items = items, hasNext = #items > 0 }
end

-- =====================================================================
-- Book details (server-rendered page + og:novel meta)
-- =====================================================================

local function fetchPage(url)
    return LIB("fetch").page(url)
end

local function metaContent(body, prop)
    local el = html_select_first(body, "meta[property='" .. prop .. "']")
    if el then return el:attr("content") end
    return nil
end

function getBookTitle(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "h1.comics-detail__title")
    if el then return string_clean(el.text) end
    return metaContent(body, "og:novel:book_name")
end

function getBookCoverImageUrl(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local og = metaContent(body, "og:image")
    if og and og ~= "" then return og end
    local img = html_select_first(body, ".de-info__box amp-img[src]:not([src*='default_cover'])")
    if img and img.src and img.src ~= "" then return img.src end
    return nil
end

function getBookDescription(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "p.comics-detail__desc")
    if el then return string_clean(el.text) end
    return nil
end

function getBookAuthor(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".comics-detail__author")
    if el then return string_clean(el.text) end
    return metaContent(body, "og:novel:author")
end

function getBookGenres(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local raw = metaContent(body, "og:novel:category")
    if not raw or raw == "" then return nil end
    local genres = {}
    for part in string.gmatch(raw, "[^,]+") do
        local g = string_trim(part)
        if g ~= "" then table.insert(genres, g) end
    end
    if #genres == 0 then return nil end
    return genres
end

local STATUS_MAP = { ["連載中"] = "Ongoing", ["已完結"] = "Completed" }

function getBookStatus(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local s = metaContent(body, "og:novel:status")
    if not s or s == "" then return nil end
    return STATUS_MAP[string_trim(s)] or string_trim(s)
end

-- =====================================================================
-- Chapter list
-- =====================================================================

-- Reader URL is derivable from the page_direct links the book page ships:
--   /user/page_direct?comic_id=X&section_slot=S&chapter_slot=C
--   -> /comic/chapter/X/S_C.html   (302 target; served 200 on baseUrl)
local function chapterUrl(href)
    local cid = string.match(href, "comic_id=([%w%._%-]+)")
    local sec = string.match(href, "section_slot=(%d+)")
    local ch  = string.match(href, "chapter_slot=(%d+)")
    if cid and sec and ch then
        return baseUrl .. "/comic/chapter/" .. cid .. "/" .. sec .. "_" .. ch .. ".html"
    end
    return absUrl(href)
end

function getChapterList(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end

    local out, seen = {}, {}
    -- #chapter-items holds the first 24 chapters, #chapters_other_list the rest;
    -- both are server-rendered in ascending order. Concatenate, dedupe, then sort
    -- by (section, chapter) so the result is old -> new regardless of site order.
    for _, sel in ipairs({
        "#chapter-items a.comics-chapters__item",
        "#chapters_other_list a.comics-chapters__item",
    }) do
        for _, el in ipairs(html_select(body, sel)) do
            local href = el.href or ""
            local url = chapterUrl(href)
            if url ~= "" and not seen[url] then
                seen[url] = true
                local span = html_select_first(el, "span")
                table.insert(out, {
                    title = span and string_clean(span.text) or "",
                    url   = url,
                    _sec  = tonumber(string.match(href, "section_slot=(%d+)")) or 0,
                    _ch   = tonumber(string.match(href, "chapter_slot=(%d+)")) or 0,
                })
            end
        end
    end

    table.sort(out, function(a, b)
        if a._sec ~= b._sec then return a._sec < b._sec end
        return a._ch < b._ch
    end)
    for _, c in ipairs(out) do c._sec, c._ch = nil, nil end
    return out
end

-- =====================================================================
-- Chapter pages (images)
-- =====================================================================

-- Page images are listed on s1/s2/s3.bzcdn.net, which 302 to a per-comic edge
-- host that is not always reachable; static-tw.baozimh.com (the site's own
-- static host) serves the same /scomic/<path> as a direct 200. Swap only the
-- host, preserving path and any query (quality/token) untouched.
local PAGE_HOST_PATTERN = "^https://s%d+%.bzcdn%.net/"
local PAGE_HOST = "https://static-tw.baozimh.com/"
local function normalizePageUrl(u)
    return (string.gsub(u, PAGE_HOST_PATTERN, PAGE_HOST))
end

function getPageList(html, url)
    local body = html
    if not body or body == "" then
        local r = http_get(url)
        if not r.success then return {} end
        body = r.body
    end

    local pages, seen = {}, {}
    -- Primary source: the reader embeds each page URL in an amp-state JSON block
    -- ({"url": "https://s1.bzcdn.net/scomic/..."}), in page order. Entity-escaped
    -- quotes (&quot;) can appear after the app's jsoup round-trip.
    local decoded = string.gsub(body, "&quot;", '"')
    for raw in string.gmatch(decoded, '"url"%s*:%s*"(https[^"]+)"') do
        local u = normalizePageUrl(raw)
        if not seen[u] then seen[u] = true; table.insert(pages, u) end
    end

    if #pages == 0 then
        for _, img in ipairs(html_select(body, "amp-img.comic-contain__item")) do
            local src = normalizePageUrl(img.src or "")
            if src ~= "" and not seen[src] then seen[src] = true; table.insert(pages, src) end
        end
    end

    if #pages == 0 then
        log_error("no page images found for " .. tostring(url))
    end
    return pages
end

function getChapterText(html, url)
    local out = {}
    for _, src in ipairs(getPageList(html, url)) do
        -- & -> &amp;: jsoup decodes the attribute when parsing <img>
        local safe = string.gsub(src, "&", "&amp;")
        table.insert(out, '<img src="' .. safe .. '">')
    end
    return table.concat(out, "\n")
end
