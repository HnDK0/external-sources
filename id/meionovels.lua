-- ── Metadata ──────────────────────────────────────────────────────────────────
id             = "meionovels"
name           = "MeioNovels"
version        = "1.1.4"
baseUrl        = "https://meionovels.com"
language       = "id"
icon           = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/meionovels.png"
search_filters = true

-- Новые сборки приложения рисуют рейтинг и topRightBadge вместе и выставляют
-- этот флаг. Старые сборки прячут рейтинг при topRightBadge, поэтому только
-- в них рейтинг добавляется в текст бейджа.
local DUAL_BADGE = rawget(_G, "card_badge_with_rating") == true

-- ── Guard: old app builds without require_lib ────────────────────────────────
-- Top-level must load without require_lib (otherwise the plugin silently
-- disappears from the sources list) — pcall-tryLib pattern (latanime M9).
local libErr = nil
local HAS_LIBS = type(require_lib) == "function"

local function tryLib(name)
    if not HAS_LIBS then return nil end
    local ok, res = pcall(require_lib, name)
    if not ok then libErr = tostring(res) return nil end
    return res
end

local CATLIB     = tryLib("catalog")
local FETCHLIB   = tryLib("fetch")
local METALIB    = tryLib("meta")
local CONTENTLIB = tryLib("content")
local URLLIB     = tryLib("urls")

-- ── Helpers ───────────────────────────────────────────────────────────────────

local function absUrl(href)
    if URLLIB then return URLLIB.absUrl(baseUrl, href) end
    if not href or href == "" then return "" end
    if string_starts_with(href, "http") then return href end
    if string_starts_with(href, "//") then return "https:" .. href end
    return url_resolve(baseUrl, href)
end

local function nextPage(index)
    if CATLIB then return CATLIB.nextIndex(index) end
    return (index or 0) + 1
end

local _pageCache = {}

local function fetchPage(url)
    if FETCHLIB then return FETCHLIB.page(url) end
    if _pageCache[url] then return _pageCache[url] end
    local r = http_get(url)
    if r.success then
        _pageCache[url] = r.body
        return r.body
    end
    return nil
end

local function applyStandardContentTransforms(text)
    if not text or text == "" then return "" end
    if CONTENTLIB then
        return CONTENTLIB.standardTransforms(text, { domain = baseUrl, lang = "id" })
    end
    text = string_normalize(text)
    local domain = baseUrl:gsub("https?://", ""):gsub("^www%.", ""):gsub("/$", "")
    text = regex_replace(text, "(?i)" .. domain .. ".*?\\n", "")
    text = regex_replace(text, "(?i)\\A[\\s\\p{Z}\\uFEFF]*((Bab\\s+\\d+|Chapter\\s+\\d+)[^\\n\\r]*[\\n\\r\\s]*)+", "")
    text = regex_replace(text, "(?im)^\\s*(Penerjemah|Editor|Proofreader|Baca\\s+(di|novel|lanjutan)|Sumber|Donasi|Trakteer)[:\\s][^\\n\\r]{0,70}(\\r?\\n|$)", "")
    return string_trim(text)
end

-- Rating text from the card / book page -> bare 0..5 number string, or nil.
local function parseRating(raw)
    if type(raw) ~= "string" then return nil end
    local n = string_clean(raw):match("(%d+[%.,]?%d*)")
    if not n then return nil end
    return (n:gsub(",", "."))
end

-- Indonesian date "27 Desember 2026" -> "YYYY-MM-DD", or nil.
local ID_MONTHS = {
    Januari = "01", Februari = "02", Maret = "03", April = "04",
    Mei = "05", Juni = "06", Juli = "07", Agustus = "08",
    September = "09", Oktober = "10", November = "11", Desember = "12",
}

local function parseIndonesianDate(raw)
    if type(raw) ~= "string" then return nil end
    local day, month, year = string_clean(raw):match("(%d%d?)%s+([%a]+)%s+(%d%d%d%d)")
    if not day then return nil end
    local mm = ID_MONTHS[month]
    if not mm then return nil end
    return year .. "-" .. mm .. "-" .. string.format("%02d", tonumber(day))
end

local function extractUpdateDate(body)
    if type(body) ~= "string" then return nil end
    local raw = body:match("<dt[^>]*>%s*Update Terakhir%s*</dt>%s*<dd[^>]*>(.-)</dd>")
    return parseIndonesianDate(raw)
end

local function extractChapterCount(body)
    if type(body) ~= "string" then return nil end
    return body:match("<dd[^>]*>%s*(%d+)%s*</dd>%s*<dt[^>]*>%s*Chapter%s*</dt>")
end

-- ── Catalog ───────────────────────────────────────────────────────────────────

local CARD_STATUS = {
    Berjalan    = "Ongoing",
    Tamat       = "Completed",
    Hiatus      = "Hiatus",
    Dihentikan  = "Dropped",
}

local function parseCatalogPage(body)
    local items = {}
    for _, card in ipairs(html_select(body, "article.panel")) do
        local titleEl = html_select_first(card.html, "h3 a")
        if titleEl then
            local bookUrl = absUrl(titleEl.href)
            if bookUrl ~= "" then
                local cover = html_attr(card.html, "img", "src")
                local rEl = html_select_first(card.html, "span[title$='penilai'] b")
                local item = {
                    title  = string_clean(titleEl.text),
                    url    = bookUrl,
                    cover  = cover ~= "" and absUrl(cover) or nil,
                    rating = rEl and parseRating(rEl.text) or nil,
                }

                -- Верхние бейджи (VIP / New / HTL). В старых сборках
                -- topRightBadge перекрывает нативный рейтинг, поэтому там
                -- рейтинг дописывается в бейдж; новые сборки показывают его рядом.
                local tops, topSeen = {}, {}
                for _, s in ipairs(html_select(card.html, "span.absolute.top-2")) do
                    local t = string_clean(s.text)
                    if t ~= "" and not topSeen[t] then
                        topSeen[t] = true
                        tops[#tops + 1] = t
                    end
                end
                if #tops > 0 then
                    local badge = table.concat(tops, " · ")
                    if item.rating and not DUAL_BADGE then
                        badge = badge .. " · ★ " .. item.rating
                    end
                    item.topRightBadge = badge
                end

                -- Status badge (span.ml-auto; <time> also has ml-auto but is not a span).
                local stEl = html_select_first(card.html, "span.ml-auto")
                if stEl then
                    local st = CARD_STATUS[string_clean(stEl.text)]
                    if st then item.bottomLeftBadge = st end
                end

                -- Latest chapter number from the card's chapter link; bonus
                -- entries (Kata Penutup / Tentang Penulis) have no chapter- link.
                local chEl = html_select_first(card.html, "a[href*='/chapter-']")
                local num = chEl and chEl.href and chEl.href:match("chapter%-(%d+)")
                if num then item.bottomRightBadge = num .. " ch" end

                table.insert(items, item)
            end
        end
    end
    local hasNext = html_select_first(body, "nav[role='navigation'] a[rel='next']") ~= nil
    return items, hasNext
end

local function catalogUrl(page, query, filters)
    local parts = { "page=" .. tostring(page) }
    if query and query ~= "" then
        parts[#parts + 1] = "q=" .. url_encode(query)
    end
    if type(filters) == "table" then
        local q = filters["_query"]
        if type(q) == "table" then
            local words = {}
            for _, w in ipairs(q) do
                if type(w) == "string" and w ~= "" then words[#words + 1] = w end
            end
            q = table.concat(words, " ")
        end
        if type(q) == "string" and q ~= "" then
            parts[#parts + 1] = "q=" .. url_encode(q)
        end
        for _, key in ipairs({ "sort", "type", "status", "jalur" }) do
            local v = filters[key]
            if type(v) == "string" and v ~= "" then
                parts[#parts + 1] = key .. "=" .. url_encode(v)
            end
        end
        local genres = filters["genre_included"]
        if type(genres) == "table" then
            for _, g in ipairs(genres) do
                if type(g) == "string" and g ~= "" then
                    parts[#parts + 1] = "genre[]=" .. url_encode(g)
                end
            end
        end
    end
    return baseUrl .. "/jelajahi?" .. table.concat(parts, "&")
end

function getCatalogList(index)
    local r = http_get(catalogUrl(nextPage(index)))
    if not r.success then return { items = {}, hasNext = false } end
    local items, hasNext = parseCatalogPage(r.body)
    return { items = items, hasNext = hasNext }
end

function getCatalogSearch(index, query)
    local r = http_get(catalogUrl(nextPage(index), query))
    if not r.success then return { items = {}, hasNext = false } end
    local items, hasNext = parseCatalogPage(r.body)
    return { items = items, hasNext = hasNext }
end

function getCatalogFiltered(index, filters)
    local r = http_get(catalogUrl(nextPage(index), nil, filters))
    if not r.success then return { items = {}, hasNext = false } end
    local items, hasNext = parseCatalogPage(r.body)
    return { items = items, hasNext = hasNext }
end

-- ── Book details ──────────────────────────────────────────────────────────────

function getBookTitle(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "h1")
    return el and string_clean(el.text) or nil
end

function getBookCoverImageUrl(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local cover = html_attr(body, "meta[property='og:image']", "content")
    if cover == "" then return nil end
    return absUrl(cover)
end

function getBookDescription(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "#sinopsis")
    if not el then return nil end
    local text = string_trim(html_text(el.html))
    return text ~= "" and text or nil
end

function getBookAuthor(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local names, seen = {}, {}
    for _, a in ipairs(html_select(body, "a[href*='/novel-author/']")) do
        local n = string_clean(a.text)
        if n ~= "" and not seen[n] then
            seen[n] = true
            names[#names + 1] = n
        end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

function getBookGenres(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return {} end
    local anchors = html_select(body, "a[href*='/novel-genre/']")
    if METALIB then return METALIB.collectGenres(anchors, { clean = true }) end
    local genres, seen = {}, {}
    for _, a in ipairs(anchors) do
        local g = string_clean(a.text)
        if g ~= "" and not seen[g] then
            seen[g] = true
            genres[#genres + 1] = g
        end
    end
    return genres
end

function getBookRating(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "span[data-rating-average]")
    return el and parseRating(el.text) or nil
end

function getBookStatus(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "span.bg-violet-dim")
    if not el then return nil end
    local raw = string_clean(el.text)
    if raw == "" then return nil end
    local tail = string_trim(raw:match("([^·]+)$") or raw)
    local map = {
        Berjalan    = "Ongoing",
        Tamat       = "Completed",
        Hiatus      = "Hiatus",
        Dihentikan  = "Dropped",
    }
    return map[tail] or tail
end

function getBookLastUpdate(bookUrl)
    local body = fetchPage(bookUrl)
    if not body then return nil end
    return extractUpdateDate(body)
end

-- ── Chapter list ──────────────────────────────────────────────────────────────

local MAX_CHAPTER_PAGES = 200

local function jsonPostConfig(referer, csrf)
    -- Sec-Fetch trio measured required for /baca/daftar and /baca/isi:
    -- without them the site answers 403 {kode="peramban"}.
    local headers = {
        ["Accept"]           = "application/json",
        ["Content-Type"]     = "application/json",
        ["X-Requested-With"] = "XMLHttpRequest",
        ["Referer"]          = referer,
        ["Sec-Fetch-Site"]   = "same-origin",
        ["Sec-Fetch-Mode"]   = "cors",
        ["Sec-Fetch-Dest"]   = "empty",
    }
    if csrf and csrf ~= "" then headers["X-CSRF-TOKEN"] = csrf end
    return { headers = headers, charset = "UTF-8" }
end

local function extractListMeta(body)
    if type(body) ~= "string" then return nil end
    local novelId = body:match("\\u0022novel\\u0022:(%d+)")
    local token = body:match("\\u0022token\\u0022:\\u0022([A-Za-z0-9_%.%-]+)")
    if not novelId or not token then return nil end
    local csrf = html_attr(body, "meta[name='csrf-token']", "content")
    return novelId, token, csrf
end

local function requestDaftar(novelId, token, page, csrf, bookUrl)
    local payload = json_stringify({
        novel  = tonumber(novelId),
        token  = token,
        params = { page = tostring(page) },
    })
    local resp = http_post(baseUrl .. "/baca/daftar", payload, jsonPostConfig(bookUrl, csrf))
    local data = type(resp.body) == "string" and json_parse(resp.body) or nil
    if type(data) == "table" then
        if type(data.html) == "string" and data.html ~= "" then return data.html end
        if data.kode == "token" then return nil, "token" end
        if data.pesan or data.kode then return nil, tostring(data.kode or data.pesan) end
    end
    if resp.code == 419 then return nil, "token" end
    return nil, "http_" .. tostring(resp.code)
end

function getChapterList(bookUrl)
    -- Tokens expire quickly (~90-120 s), so always fetch a fresh book page here.
    local pageResp = http_get(bookUrl)
    if not pageResp.success then return {} end
    local novelId, token, csrf = extractListMeta(pageResp.body)
    if not novelId or not token then
        log_error("meionovels: chapter list token not found on " .. tostring(bookUrl))
        return {}
    end

    local chapters, seen = {}, {}
    local refreshed = false
    local page = 1
    while page <= MAX_CHAPTER_PAGES do
        local html, err = requestDaftar(novelId, token, page, csrf, bookUrl)
        if not html and err == "token" and not refreshed then
            refreshed = true
            local fresh = http_get(bookUrl)
            if fresh.success then
                local newId, newToken, newCsrf = extractListMeta(fresh.body)
                if newId and newToken then
                    novelId, token, csrf = newId, newToken, newCsrf
                    html, err = requestDaftar(novelId, token, page, csrf, bookUrl)
                end
            end
        end
        if not html then
            log_error("meionovels: chapter list page " .. tostring(page) .. " failed: " .. tostring(err))
            break
        end

        local added = 0
        -- Each chapter group is a div.overflow-hidden wrapper; LN groups carry
        -- an h3 "Volume N" heading, flat books have none. The decoy a.trap-link
        -- sits inside .chapter-scroll (/baca/arsip/.../chapter-363), so require
        -- a real /novel/<slug>/<chapter>/ reader URL. LN chapters use
        -- volume-N-chapter-M and named slugs (prolog, selingan, epilog, ...).
        for _, box in ipairs(html_select(html, "#daftar-chapter div.overflow-hidden")) do
            local volEl = html_select_first(box.html, "h3 button span")
            local volTitle = volEl and string_clean(volEl.text) or ""
            if volTitle == "" then volTitle = nil end
            for _, a in ipairs(html_select(box.html, ".chapter-scroll a[href*='/novel/']")) do
                local chUrl = absUrl(a.href)
                if chUrl:match("^https?://[^/]+/novel/[^/]+/[^/#?]+/?$") and not seen[chUrl] then
                    seen[chUrl] = true
                    local spans = html_select(a.html, "span")
                    local label = spans[1] and string_clean(spans[1].text) or ""
                    local subtitle = spans[2] and string_clean(spans[2].text) or ""
                    if label == "" then
                        local num = chUrl:match("chapter%-(%d+)")
                        label = num and ("Chapter " .. num) or string_clean(a.text)
                    end
                    if subtitle ~= "" then label = label .. ": " .. subtitle end
                    -- Paid chapters carry a lock span (title="Chapter terkunci — N koin").
                    if html_select_first(a.html, "span[title*='terkunci']") ~= nil then
                        label = label .. " 🔒"
                    end
                    local title = string_clean(label)
                    if volTitle and string.lower(title):sub(1, #volTitle) ~= string.lower(volTitle) then
                        title = volTitle .. " · " .. title
                    end
                    local volNum = chUrl:match("/volume%-(%d+)%-chapter%-%d+/?$")
                    chapters[#chapters + 1] = {
                        title  = title,
                        url    = chUrl,
                        volume = volTitle or (volNum and ("Volume " .. volNum) or nil),
                    }
                    added = added + 1
                end
            end
        end
        if added == 0 then break end
        if not html_select_first(html, "a[rel='next']") then break end
        page = page + 1
    end
    return chapters
end

function getChapterListHash(bookUrl)
    -- Direct http_get (never cached): the hash must change when chapters/update change.
    local r = http_get(bookUrl)
    if not r.success then return nil end
    local count = extractChapterCount(r.body)
    local date = extractUpdateDate(r.body)
    if not count and not date then return nil end
    return "chapters_" .. tostring(count or "") .. "_" .. tostring(date or "")
end

-- ── Chapter text ──────────────────────────────────────────────────────────────

local function bxor8(a, b)
    local r, p = 0, 1
    for _ = 1, 8 do
        if a % 2 ~= b % 2 then r = r + p end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        p = p * 2
    end
    return r
end

local function decryptChapter(data)
    local key = base64_decode_bytes(data.k)
    if type(key) ~= "string" or key == "" then return nil end
    local chunks = {}
    for _, c in ipairs(data.p) do
        if type(c) == "table" and tonumber(c[1]) and type(c[2]) == "string" then
            chunks[#chunks + 1] = c
        end
    end
    if #chunks == 0 then return nil end
    table.sort(chunks, function(a, b) return tonumber(a[1]) < tonumber(b[1]) end)
    local klen = #key
    local out = {}
    for _, c in ipairs(chunks) do
        local raw = base64_decode_bytes(c[2])
        if type(raw) ~= "string" then return nil end
        local offset = tonumber(c[1]) or 0
        local chars = {}
        for i = 1, #raw do
            local kb = key:byte(((i - 1 + offset) % klen) + 1)
            chars[i] = string.char(bxor8(raw:byte(i), kb))
        end
        out[#out + 1] = table.concat(chars)
    end
    return table.concat(out)
end

local function requestIsi(chapterId, token, csrf, referer)
    local payload = json_stringify({
        chapter = tonumber(chapterId),
        token   = token,
    })
    local resp = http_post(baseUrl .. "/baca/isi", payload, jsonPostConfig(referer, csrf))
    local data = type(resp.body) == "string" and json_parse(resp.body) or nil
    if type(data) == "table" then
        if type(data.k) == "string" and type(data.p) == "table" then return data end
        if data.kode == "token" then return nil, "token" end
        if data.pesan or data.kode then return nil, tostring(data.pesan or data.kode) end
    end
    if resp.code == 419 then return nil, "token" end
    return nil, "http_" .. tostring(resp.code)
end

local function readChapterMeta(html)
    if type(html) ~= "string" then return nil end
    local chapterId = html:match("chapterId:%s*(%d+)")
    local token = html:match("contentToken:%s*'([^']+)'")
    if not chapterId or not token then return nil end
    local csrf = html_attr(html, "meta[name='csrf-token']", "content")
    return chapterId, token, csrf
end

-- A paid chapter page has no readable content: contentToken is null and the
-- page shows "Chapter ini terkunci".
local function looksLocked(html)
    if type(html) ~= "string" then return false end
    if html:find("Chapter ini terkunci", 1, true) then return true end
    return html:match("contentToken%s*:%s*null") ~= nil
end

local function showLockedError(url)
    show_error("MeioNovels", "This chapter is locked (paid). Chapters marked 🔒 in the chapter list need to be unlocked on the site.", url)
end

function getChapterText(html, url)
    if rawget(_G, "base64_decode_bytes") == nil then
        show_error("MeioNovels", "This chapter needs a newer app version (base64_decode_bytes is missing).")
        return nil
    end
    if looksLocked(html) then
        showLockedError(url)
        return nil
    end
    local chapterId, token, csrf = readChapterMeta(html)
    local pageHtml = html
    if not chapterId then
        local r = http_get(url)
        if not r.success then return nil end
        pageHtml = r.body
        if looksLocked(pageHtml) then
            showLockedError(url)
            return nil
        end
        chapterId, token, csrf = readChapterMeta(pageHtml)
    end
    if not chapterId or not token then
        log_error("meionovels: chapter tokens not found for " .. tostring(url))
        return nil
    end

    local data, err = requestIsi(chapterId, token, csrf, url)
    if not data and err == "token" then
        local fresh = http_get(url)
        if fresh.success then
            pageHtml = fresh.body
            local newId, newToken, newCsrf = readChapterMeta(pageHtml)
            if newId and newToken then
                chapterId, token, csrf = newId, newToken, newCsrf
                data, err = requestIsi(chapterId, token, csrf, url)
            end
        end
    end
    if not data then
        if err and not err:match("^http_") and err ~= "token" then
            show_error("MeioNovels", err)
            return nil
        end
        log_error("meionovels: chapter content failed for " .. tostring(url) .. ": " .. tostring(err))
        return nil
    end

    local decrypted = decryptChapter(data)
    if not decrypted or decrypted == "" then return nil end
    decrypted = regex_replace(decrypted, "[\\u200B-\\u200D\\u2060\\uFEFF]", "")
    local text = html_text(decrypted)
    if not text or text == "" then return nil end
    return applyStandardContentTransforms(text)
end

-- ── Filters ───────────────────────────────────────────────────────────────────

function getFilterList()
    return {
        {
            type         = "select",
            key          = "sort",
            label        = "Urutkan",
            defaultValue = "terbaru",
            options = {
                { value = "terbaru", label = "Update Terbaru"     },
                { value = "baru",    label = "Novel Baru"         },
                { value = "populer", label = "Paling Populer"     },
                { value = "rating",  label = "Rating Tertinggi"   },
                { value = "dibaca",  label = "Paling Banyak Dibaca" },
                { value = "az",      label = "A-Z"                },
            },
        },
        {
            type         = "select",
            key          = "type",
            label        = "Tipe",
            defaultValue = "",
            options = {
                { value = "",                   label = "Semua"             },
                { value = "light_novel_jepang", label = "Light Novel Jepang" },
                { value = "web_novel_china",    label = "Web Novel China"   },
                { value = "web_novel_korea",    label = "Web Novel Korea"   },
                { value = "web_novel_jepang",   label = "Web Novel Jepang"  },
                { value = "web_novel_original", label = "Web Novel Original" },
            },
        },
        {
            type         = "select",
            key          = "status",
            label        = "Status",
            defaultValue = "",
            options = {
                { value = "",          label = "Semua"      },
                { value = "ongoing",   label = "Berjalan"   },
                { value = "completed", label = "Tamat"      },
                { value = "hiatus",    label = "Hiatus"     },
                { value = "dropped",   label = "Dihentikan" },
            },
        },
        {
            type         = "select",
            key          = "jalur",
            label        = "Jalur",
            defaultValue = "",
            options = {
                { value = "",   label = "Semua" },
                { value = "htl", label = "HTL"  },
            },
        },
        {
            type  = "checkbox",
            key   = "genre",
            label = "Genre",
            options = {
                { value = "action",          label = "Action"          },
                { value = "adventure",       label = "Adventure"       },
                { value = "comedy",          label = "Comedy"          },
                { value = "cooking",         label = "Cooking"         },
                { value = "drama",           label = "Drama"           },
                { value = "ecchi",           label = "Ecchi"           },
                { value = "fanfiction",      label = "Fanfiction"      },
                { value = "fantasy",         label = "Fantasy"         },
                { value = "gender-bender",   label = "Gender Bender"   },
                { value = "harem",           label = "Harem"           },
                { value = "historical",      label = "Historical"      },
                { value = "horror",          label = "Horror"          },
                { value = "isekai",          label = "Isekai"          },
                { value = "josei",           label = "Josei"           },
                { value = "magic",           label = "Magic"           },
                { value = "martial-arts",    label = "Martial Arts"    },
                { value = "mature",          label = "Mature"          },
                { value = "mecha",           label = "Mecha"           },
                { value = "musik",           label = "Musik"           },
                { value = "mystery",         label = "Mystery"         },
                { value = "one-shot",        label = "One shot"        },
                { value = "psychological",   label = "Psychological"   },
                { value = "reverse-harem",   label = "Reverse Harem"   },
                { value = "romance",         label = "Romance"         },
                { value = "school-life",     label = "School Life"     },
                { value = "sci-fi",          label = "Sci-fi"          },
                { value = "seinen",          label = "Seinen"          },
                { value = "shoujo",          label = "Shoujo"          },
                { value = "shoujo-ai",       label = "Shoujo Ai"       },
                { value = "shounen",         label = "Shounen"         },
                { value = "slice-of-life",   label = "Slice of Life"   },
                { value = "smut",            label = "Smut"            },
                { value = "sports",          label = "Sports"          },
                { value = "supernatural",    label = "Supernatural"    },
                { value = "tragedy",         label = "Tragedy"         },
                { value = "virtual-reality", label = "Virtual Reality" },
                { value = "wuxia",           label = "Wuxia"           },
                { value = "xianxia",         label = "Xianxia"         },
                { value = "xuanhuan",        label = "Xuanhuan"        },
                { value = "yuri",            label = "Yuri"            },
            },
        },
    }
end
