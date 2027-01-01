-- ── Metadata ──

id       = "kiryuu"
name     = "Kiryuu"
version  = "1.0.0"
baseUrl  = "https://v8.kiryuu.to/"
language = "id"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/kiryuu.png"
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

-- The app's image loader treats AVIF as undecodable (ImageCacheConfig rejects
-- image/avif), while Kiryuu uploads some covers as .avif only (no jpg/webp
-- sibling exists). WordPress Photon (i0.wp.com) re-encodes those AVIF originals
-- to webp/jpeg (verified: 157/157 sampled covers, never image/avif), so only
-- AVIF URLs are routed through it; every other cover/page keeps its original URL.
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

-- Book link in a card: /manga/<slug>/; chapter links start with /chapter-
local function cardBookUrl(card)
    for _, a in ipairs(html_select(card, "a[href]")) do
        local href = a.href or ""
        if not href:find("/chapter-", 1, true) and href:match("/manga/[^/]+/?$") then
            return absUrl(href)
        end
    end
    return nil
end

-- Book type badge: alt of the svg icon (manhwa -> Manhwa)
local function typeBadge(card)
    local img = html_select_first(card, "img[src*='/static/svg/']")
    if not img then return nil end
    local alt = string_clean(img:attr("alt") or "")
    if alt == "" then return nil end
    return alt:sub(1, 1):upper() .. alt:sub(2)
end

-- Status in a card: <p class="font-normal text-xs">Ongoing</p>
local function cardStatus(card)
    local el = html_select_first(card, "p.font-normal.text-xs")
    if not el then return nil end
    local v = string_clean(el.text)
    if v == "" then return nil end
    return v
end

-- Card rating: site scale 10, the app needs an explicit "/10".
-- 0.00 means no ratings — omit the key.
local function cardRating(card, primarySelector, fallbackSelector)
    local el = html_select_first(card, primarySelector) or html_select_first(card, fallbackSelector)
    if not el then return nil end
    local v = string_clean(el.text)
    local n = tonumber((v:gsub(",", ".")))
    if not v or v == "" or not n or n <= 0 or n > 10 then return nil end
    return v .. "/10"
end

-- Catalog/search card: vertical variant (h1, .numscore) and
-- horizontal variant (a.text-base, span.text-yellow-400) live in one div
local function parseCards(cards)
    local items = {}
    for _, card in ipairs(cards) do
        local titleEl = html_select_first(card, "h1") or html_select_first(card, "a.text-base")
        local url = cardBookUrl(card)
        local title = titleEl and string_clean(titleEl.text) or ""
        if title ~= "" and url then
            local item = { title = title, url = url }
            local img = html_select_first(card, "img.wp-post-image")
            if img and (img.src or "") ~= "" then
                item.cover = imageUrl(img.src)
            end
            local rating = cardRating(card, ".numscore", "span.text-yellow-400")
            if rating then item.rating = rating end
            -- The app draws the rating (yellow star); the type is a separate
            -- badge beside it when the app build supports that.
            local badge = typeBadge(card)
            if badge and (DUAL_BADGE or not rating) then item.topRightBadge = badge end
            local status = cardStatus(card)
            if status then item.bottomLeftBadge = status end
            local chEl = html_select_first(card, "a[href*='/chapter-'] p")
            if chEl then
                local num = string_clean(chEl.text):match("^Chapter%s+([%d%.]+)")
                if num then item.bottomRightBadge = "Ch " .. num end
            end
            table.insert(items, item)
        end
    end
    return items
end

-- ── Catalog ──

-- Manga Lists (catalog, search and filters) is /advanced-search/; its first
-- response equals advanced_search with empty filters and the popular default
-- sort (same as opening the site page).
function getCatalogList(index)
    return getCatalogFiltered(index, {})
end

function getCatalogSearch(index, query)
    local body = "nonce=&query=" .. LIB("catalog").urlEncode(query or "")
        .. "&page=" .. (index + 1)
        .. "&order=desc&orderby=popular&inclusion=OR&exclusion=OR"
    -- The engine sets Referer itself (same root domain as baseUrl);
    -- X-Requested-With has no default
    local r = http_post(baseUrl .. "wp-admin/admin-ajax.php?action=advanced_search", body, {
        headers = { ["X-Requested-With"] = "XMLHttpRequest" },
    })
    if not r.success then return { items = {}, hasNext = false } end

    -- Response is a flat sequence of card <div>s without a common container
    local wrapped = "<div id='sres'>" .. r.body .. "</div>"
    local items = parseCards(html_select(wrapped, "#sres > div"))
    return { items = items, hasNext = #items > 0 }
end

-- ── Catalog filters ──

function getFilterList()
    return {
        {
            type             = "sort",
            key              = "sort",
            label            = "Sort By",
            defaultValue     = "popular",
            defaultAscending = false,
            options = {
                { value = "popular",    label = "Popular"    },
                { value = "rating",     label = "Rating"     },
                { value = "updated",    label = "Updated"    },
                { value = "bookmarked", label = "Bookmarked" },
                { value = "title",      label = "Title"      },
            },
        },
        {
            type         = "select",
            key          = "type",
            label        = "Type",
            defaultValue = "",
            options = {
                { value = "",           label = "All"        },
                { value = "comic",      label = "Comic"      },
                { value = "indonesian", label = "Indonesian" },
                { value = "manga",      label = "Manga"      },
                { value = "mangatoon",  label = "Mangatoon"  },
                { value = "manhua",     label = "Manhua"     },
                { value = "manhwa",     label = "Manhwa"     },
                { value = "novel",      label = "Novel"      },
            },
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options = {
                { value = "",          label = "All"       },
                { value = "ongoing",   label = "Ongoing"   },
                { value = "completed", label = "Completed" },
                { value = "on-hiatus", label = "On Hiatus" },
                { value = "cancelled", label = "Cancelled" },
                { value = "unknown",   label = "Unknown"   },
            },
        },
        {
            type  = "tristate",
            key   = "genre",
            label = "Genre",
            options = {
                { value = "4-koma",            label = "4-Koma" },
                { value = "action",            label = "Action" },
                { value = "adaptation",        label = "Adaptation" },
                { value = "adult",             label = "Adult" },
                { value = "adventure",         label = "Adventure" },
                { value = "animals",           label = "Animals" },
                { value = "anthology",         label = "Anthology" },
                { value = "antihero",          label = "Antihero" },
                { value = "apocalypse",        label = "apocalypse" },
                { value = "award-winning",     label = "Award Winning" },
                { value = "beasts",            label = "Beasts" },
                { value = "bodyswap",          label = "Bodyswap" },
                { value = "boys-love",         label = "Boys' Love" },
                { value = "bully",             label = "Bully" },
                { value = "cartoon",           label = "Cartoon" },
                { value = "childhood-friends", label = "Childhood Friends" },
                { value = "comedy",            label = "Comedy" },
                { value = "comic",             label = "Comic" },
                { value = "cooking",           label = "Cooking" },
                { value = "crime",             label = "Crime" },
                { value = "crossdressing",     label = "Crossdressing" },
                { value = "dance",             label = "Dance" },
                { value = "dark-fantasy",      label = "Dark Fantasy" },
                { value = "delinquent",        label = "Delinquent" },
                { value = "delinquents",       label = "Delinquents" },
                { value = "dementia",          label = "Dementia" },
                { value = "demon",             label = "Demon" },
                { value = "demons",            label = "Demons" },
                { value = "doujinshi",         label = "Doujinshi" },
                { value = "drama",             label = "Drama" },
                { value = "dungeons",          label = "Dungeons" },
                { value = "ecchi",             label = "Ecchi" },
                { value = "emperors-daughter", label = "Emperor's daughter" },
                { value = "entertainment",     label = "Entertainment" },
                { value = "fan-colored",       label = "Fan-Colored" },
                { value = "fantas",            label = "Fantas" },
                { value = "fantasy",           label = "Fantasy" },
                { value = "fetish",            label = "Fetish" },
                { value = "full-color",        label = "Full Color" },
                { value = "game",              label = "Game" },
                { value = "games",             label = "Games" },
                { value = "gang",              label = "Gang" },
                { value = "gender-bender",     label = "Gender Bender" },
                { value = "genderswap",        label = "Genderswap" },
                { value = "ghosts",            label = "Ghosts" },
                { value = "girls",             label = "Girls" },
                { value = "girls-love",        label = "Girls' Love" },
                { value = "gore",              label = "gore" },
                { value = "gorre",             label = "gorre" },
                { value = "gyaru",             label = "Gyaru" },
                { value = "harem",             label = "Harem" },
                { value = "hentai",            label = "Hentai" },
                { value = "hero",              label = "Hero" },
                { value = "historical",        label = "Historical" },
                { value = "horror",            label = "Horror" },
                { value = "imageset",          label = "Imageset" },
                { value = "incest",            label = "Incest" },
                { value = "isekai",            label = "Isekai" },
                { value = "josei",             label = "Josei" },
                { value = "joseiw",            label = "Josei(W)" },
                { value = "kids",              label = "Kids" },
                { value = "leveling",          label = "Leveling" },
                { value = "loli",              label = "Loli" },
                { value = "lolicon",           label = "Lolicon" },
                { value = "long-strip",        label = "Long Strip" },
                { value = "mafia",             label = "Mafia" },
                { value = "magi",              label = "Magi" },
                { value = "magic",             label = "Magic" },
                { value = "magical-girls",     label = "Magical Girls" },
                { value = "martial-art",       label = "Martial Art" },
                { value = "martial-arts",      label = "Martial Arts" },
                { value = "mature",            label = "Mature" },
                { value = "mecha",             label = "Mecha" },
                { value = "medical",           label = "Medical" },
                { value = "military",          label = "Military" },
                { value = "mirror",            label = "Mirror" },
                { value = "modern",            label = "Modern" },
                { value = "monster-girls",     label = "Monster Girls" },
                { value = "monsters",          label = "Monsters" },
                { value = "murim",             label = "Murim" },
                { value = "music",             label = "Music" },
                { value = "mystery",           label = "Mystery" },
                { value = "necromancer",       label = "Necromancer" },
                { value = "ninja",             label = "Ninja" },
                { value = "non-human",         label = "Non-human" },
                { value = "office-workers",    label = "Office Workers" },
                { value = "official-colored",  label = "Official Colored" },
                { value = "one-shot",          label = "One-Shot" },
                { value = "oneshot",           label = "Oneshot" },
                { value = "overpowered",       label = "Overpowered" },
                { value = "parody",            label = "Parody" },
                { value = "pets",              label = "Pets" },
                { value = "philosophical",     label = "Philosophical" },
                { value = "police",            label = "Police" },
                { value = "post-apocalyptic",  label = "Post-Apocalyptic" },
                { value = "project",           label = "Project" },
                { value = "psychological",     label = "Psychological" },
                { value = "regression",        label = "Regression" },
                { value = "reincarnation",     label = "Reincarnation" },
                { value = "revenge",           label = "Revenge" },
                { value = "reverse-harem",     label = "Reverse Harem" },
                { value = "reverse-isekai",    label = "Reverse Isekai" },
                { value = "romance",           label = "Romance" },
                { value = "royalty",           label = "Royalty" },
                { value = "school",            label = "School" },
                { value = "school-life",       label = "School Life" },
                { value = "sci-fi",            label = "Sci-fi" },
                { value = "seinen",            label = "Seinen" },
                { value = "seinenm",           label = "Seinen(M)" },
                { value = "seinin",            label = "Seinin" },
                { value = "sexual-violence",   label = "Sexual Violence" },
                { value = "shotacon",          label = "Shotacon" },
                { value = "shoujo",            label = "Shoujo" },
                { value = "shoujo-ai",         label = "Shoujo Ai" },
                { value = "shoujog",           label = "Shoujo(G)" },
                { value = "shounen",           label = "Shounen" },
                { value = "shounen-ai",        label = "Shounen Ai" },
                { value = "shounenb",          label = "Shounen(B)" },
                { value = "shounn",            label = "Shounn" },
                { value = "showbiz",           label = "Showbiz" },
                { value = "slice-of-life",     label = "Slice of Life" },
                { value = "smut",              label = "Smut" },
                { value = "space",             label = "Space" },
                { value = "sport",             label = "Sport" },
                { value = "sports",            label = "Sports" },
                { value = "super-power",       label = "Super Power" },
                { value = "superhero",         label = "Superhero" },
                { value = "supernatural",      label = "Supernatural" },
                { value = "supranatural",      label = "Supranatural" },
                { value = "survival",          label = "Survival" },
                { value = "system",            label = "System" },
                { value = "thriller",          label = "Thriller" },
                { value = "time-travel",       label = "Time Travel" },
                { value = "traditional-games", label = "Traditional Games" },
                { value = "tragedy",           label = "Tragedy" },
                { value = "transmigration",    label = "Transmigration" },
                { value = "vampire",           label = "Vampire" },
                { value = "vampires",          label = "Vampires" },
                { value = "video-games",       label = "Video Games" },
                { value = "villainess",        label = "Villainess" },
                { value = "violence",          label = "Violence" },
                { value = "virtual-reality",   label = "Virtual Reality" },
                { value = "web-comic",         label = "Web Comic" },
                { value = "webtoon",           label = "Webtoon" },
                { value = "webtoons",          label = "Webtoons" },
                { value = "wuxia",             label = "Wuxia" },
                { value = "xianxia",           label = "Xianxia" },
                { value = "xuanhuan",          label = "Xuanhuan" },
                { value = "yaoi",              label = "Yaoi" },
                { value = "yuri",              label = "Yuri" },
                { value = "zombies",           label = "Zombies" },
            },
        },
    }
end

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

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local q = scalar(filters._query)

    local sort = scalar(filters["sort"])
    if sort == "" then sort = "popular" end
    local ascending = scalar(filters["sort_ascending"]) == "true"
    local enc = LIB("catalog").urlEncode
    -- Arrays go to advanced_search as JSON strings
    local function jsonList(v)
        local s = scalar(v)
        if s == "" then return "[]" end
        return json_stringify({ s })
    end
    local function jsonArray(v)
        if type(v) == "string" then
            if v == "" then return "[]" end
            return json_stringify({ v })
        end
        if type(v) ~= "table" or #v == 0 then return "[]" end
        local out = {}
        for _, x in ipairs(v) do
            local s = tostring(x)
            if s ~= "" then out[#out + 1] = s end
        end
        if #out == 0 then return "[]" end
        return json_stringify(out)
    end
    local body = "nonce=&query=" .. enc(q)
        .. "&page=" .. (index + 1)
        .. "&order=" .. (ascending and "asc" or "desc")
        .. "&orderby=" .. enc(sort)
        .. "&inclusion=OR&exclusion=OR"
        .. "&type=" .. enc(jsonList(filters["type"]))
        .. "&status=" .. enc(jsonList(filters["status"]))
        .. "&genre=" .. enc(jsonArray(filters["genre_included"]))
        .. "&genre_exclude=" .. enc(jsonArray(filters["genre_excluded"]))
    local r = http_post(baseUrl .. "wp-admin/admin-ajax.php?action=advanced_search", body, {
        headers = { ["X-Requested-With"] = "XMLHttpRequest" },
    })
    if not r.success then return { items = {}, hasNext = false } end

    -- Response is a flat sequence of card <div>s without a common container
    local wrapped = "<div id='sres'>" .. r.body .. "</div>"
    local items = parseCards(html_select(wrapped, "#sres > div"))
    return { items = items, hasNext = #items > 0 }
end

-- ── Book details ──

-- JSON-LD:<script type="application/ld+json"> with the book object (name, author, genre)
local function pickBook(data)
    if type(data) ~= "table" then return nil end
    if data.name and data.author and data.genre then return data end
    local graph = data["@graph"]
    if type(graph) == "table" then
        for _, node in ipairs(graph) do
            if type(node) == "table" and node.name and node.author and node.genre then
                return node
            end
        end
    end
    return nil
end

local function bookLd(html)
    if not html then return nil end
    for raw in html:gmatch("<script[^>]*ld%+json[^>]*>(.-)</script>") do
        local ok, data = pcall(json_parse, raw)
        if ok then
            local book = pickBook(data)
            if book then return book end
        end
    end
    return nil
end

function getBookTitle(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local ld = bookLd(html)
    if ld and type(ld.name) == "string" then return string_clean(ld.name) end
    local el = html_select_first(html, "h1[itemprop='name']")
    return el and string_clean(el.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    local ld = bookLd(html)
    local cover = ld and type(ld.image) == "table" and ld.image.url
    if type(cover) == "string" and cover ~= "" then return imageUrl(cover) end
    local img = html_select_first(html, "img.wp-post-image")
    if not img or (img.src or "") == "" then return nil end
    return imageUrl(img.src)
end

function getBookDescription(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return nil end
    -- Two div[itemprop='description'] nodes: truncated and full — take the longer
    local best = nil
    for _, el in ipairs(html_select(html, "div[itemprop='description']")) do
        local text = string_clean(html_text(el.html or ""))
        if text ~= "" and (not best or #text > #best) then best = text end
    end
    return best
end

function getBookAuthor(bookUrl)
    local ld = bookLd(LIB("fetch").page(bookUrl))
    if not ld then return nil end
    local author = ld.author
    if type(author) == "string" then
        local name = string_clean(author)
        return name ~= "" and name or nil
    end
    if type(author) ~= "table" then return nil end
    if type(author.name) == "string" then
        local name = string_clean(author.name)
        return name ~= "" and name or nil
    end
    local names = {}
    for _, a in ipairs(author) do
        local name = ""
        if type(a) == "table" and type(a.name) == "string" then
            name = string_clean(a.name)
        elseif type(a) == "string" then
            name = string_clean(a)
        end
        if name ~= "" then names[#names + 1] = name end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

function getBookGenres(bookUrl)
    local ld = bookLd(LIB("fetch").page(bookUrl))
    if not ld then return {} end
    return LIB("meta").collectGenres(ld.genre)
end

function getBookStatus(bookUrl)
    local ld = bookLd(LIB("fetch").page(bookUrl))
    if not ld then return nil end
    return LIB("meta").status(ld.creativeWorkStatus)
end

function getBookRating(bookUrl)
    local ld = bookLd(LIB("fetch").page(bookUrl))
    if not ld or type(ld.aggregateRating) ~= "table" then return nil end
    local v = tonumber(ld.aggregateRating.ratingValue)
    if not v or v <= 0 then return nil end
    return tostring(v) .. "/10"
end

function getBookLastUpdate(bookUrl)
    local ld = bookLd(LIB("fetch").page(bookUrl))
    if not ld or type(ld.dateModified) ~= "string" then return nil end
    return LIB("meta").normalizeDate(ld.dateModified)
end

-- ── Chapter list ──

function getChapterList(bookUrl)
    -- Drop the cached page: after the hash changed, chapters must be fresh.
    LIB("fetch").clear(bookUrl)
    local html = LIB("fetch").page(bookUrl)
    if not html then return {} end

    local chapters = {}
    for _, el in ipairs(html_select(html, "#chapter-list div[data-chapter-number]")) do
        local a = html_select_first(el, "a[href]")
        if a and (a.href or "") ~= "" then
            local titleEl = html_select_first(a, "span")
            local title = titleEl and string_clean(titleEl.text) or ""
            if title == "" then title = string_clean(a.text or "") end
            table.insert(chapters, {
                num   = tonumber(el:attr("data-chapter-number")) or 0,
                title = title,
                url   = absUrl(a.href),
            })
        end
    end

    -- DOM returns newest chapters first — sort by number (Chapter 0 exists too)
    table.sort(chapters, function(x, y) return x.num < y.num end)
    for _, ch in ipairs(chapters) do ch.num = nil end
    return chapters
end

function getChapterListHash(bookUrl)
    -- Direct http_get, not LIB("fetch"): the cache would make the hash stale
    local r = http_get(bookUrl)
    if not r.success then return "" end
    local a = html_select_first(r.body, "#chapter-list div[data-chapter-number] a[href]")
    if not a then return "" end
    -- First entry = newest chapter
    return a.href or ""
end

-- ── Chapter pages ──

function getPageList(html, url)
    local body = html
    if not body or body == "" then
        local r = http_get(url)
        if not r.success then return {} end
        body = r.body
    end

    local pages, seen = {}, {}
    for _, img in ipairs(html_select(body, "section[data-image-data] img")) do
        local src = img.src or ""
        if src == "" then src = img:attr("data-src") or "" end
        src = imageUrl(src) or ""
        if src ~= "" and not seen[src] then
            seen[src] = true
            table.insert(pages, src)
        end
    end

    if #pages == 0 then
        log_error("no page images for " .. tostring(url))
    end
    return pages
end

function getChapterText(html, url)
    local out = {}
    for _, src in ipairs(getPageList(html, url)) do
        -- & → &amp;: jsoup decodes the attribute when parsing <img>
        local safe = src:gsub("&", "&amp;")
        table.insert(out, '<img src="' .. safe .. '">')
    end
    return table.concat(out, "\n")
end
