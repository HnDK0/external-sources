-- ── Metadata ────────────────────────────────────────────────────────────────
id       = "wcshuba"
name     = "Wucuo Shuba"
version  = "1.0.1"
baseUrl  = "https://www.wcshuba.com/"
language = "zh"
charset  = "UTF-8"
icon     = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/wcshuba.png"

-- The slider WAF answers 403 with `server: cloudflare`, which the core's
-- challenge detector reads as a CF challenge by headers alone — the plugin
-- would never see that page. The site's gate is a plain verify GET (below),
-- so opt out of the CF flow for this host and handle it in Lua.
cf_options = { whitelist = true }

-- ── Site notes ──────────────────────────────────────────────────────────────
-- wcshuba (無錯書吧) serves every path behind a "huadong" slider WAF: the
-- first request from a fresh session answers 403 with a drag-slider page
-- that loads /huadong_<hash>_<key>.js. That script calls
--   /<hash>_yanzheng_huadong.php?type={t}&key={k}&value={md5}
-- where value = md5hex(decimal(charCode+1) per char). The verify GET sets an
-- httponly cookie (1 h) that unlocks the site. key/value/type are per-page,
-- so they are parsed from the challenge and its script on demand.
--
-- URL patterns:
--   Book:      /book/{id}.html
--   Chapters:  /chapterlist/{id}.html, then /chapterlist/{id}/{n}.html
--              (100 chapters per page); chapter URLs live in an inline
--              obfuscated payload, anchors only carry the titles.
--   Read:      /read/{id}/{chapterId}.html; body is an obfuscated JSON blob
--              {c: [html chunks], o: [order], p: prev, n: next}.
--   Catalog:   /sort/ and /sort/{n}.html (all novels), 30 per page
--   Search:    /search/?searchkey={q}, /search/{n}?searchkey={q}
--
-- Both a PC and a WAP copy of each book list are in the markup, so items
-- are de-duplicated by URL.

-- ── Helpers ─────────────────────────────────────────────────────────────────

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

local function ensureEngine()
    local missing = {}
    if rawget(_G, "base64_decode_bytes") == nil then missing[#missing + 1] = "base64_decode_bytes" end
    if rawget(_G, "md5") == nil then missing[#missing + 1] = "md5" end
    if #missing > 0 then
        show_error("Requires NoveLA update",
            "This plugin needs new engine functions: " .. table.concat(missing, ", ") ..
            ". Update the application.")
        error("Requires NoveLA update (" .. table.concat(missing, ",") .. ")", 0)
    end
end

-- ── Obfuscated payload decoding ─────────────────────────────────────────────
-- Chapter-list and chapter-text pages carry a base64-like payload in a random
-- data-* attribute plus one inline decoder script whose variable names,
-- algorithm and constants change on every response. Only five templates have
-- been observed; each decoder below takes its constants out of the script.

local function xorInt(a, b)
    local r, bit = 0, 1
    while a > 0 or b > 0 do
        local x, y = a % 2, b % 2
        if x ~= y then r = r + bit end
        a = (a - x) / 2
        b = (b - y) / 2
        bit = bit * 2
    end
    return r
end

-- 32-bit LCG: (state * mult + inc) mod 2^32. Split state into 16-bit halves
-- so every intermediate stays below 2^53 (LuaJ numbers are doubles).
local function lcgNext(state, mult, inc)
    local hi = math.floor(state / 65536)
    local lo = state - hi * 65536
    local low = (lo * mult) % 4294967296
    local high = ((hi * mult) % 65536) * 65536
    return (low + high + inc) % 4294967296
end

-- Safe integer evaluator for the JS key-array expressions ((32+64), (143^54),
-- (355-147), ...). JS `^` is bitwise XOR, lower precedence than + and -.
local function parseIntExpr(expr)
    local pos, n = 1, #expr
    local function skip()
        while pos <= n and string.match(string.sub(expr, pos, pos), "%s") do pos = pos + 1 end
    end
    local parseXor
    local function parseFactor()
        skip()
        local ch = string.sub(expr, pos, pos)
        if ch == "(" then
            pos = pos + 1
            local v = parseXor()
            skip()
            if string.sub(expr, pos, pos) == ")" then pos = pos + 1 end
            return v
        elseif ch == "-" then
            pos = pos + 1
            return -parseFactor()
        end
        local st = pos
        while pos <= n and string.match(string.sub(expr, pos, pos), "%d") do pos = pos + 1 end
        return tonumber(string.sub(expr, st, pos - 1)) or 0
    end
    local function parseMul()
        local v = parseFactor()
        while true do
            skip()
            if string.sub(expr, pos, pos) ~= "*" then break end
            pos = pos + 1
            v = v * parseFactor()
        end
        return v
    end
    local function parseAdd()
        local v = parseMul()
        while true do
            skip()
            local ch = string.sub(expr, pos, pos)
            if ch ~= "+" and ch ~= "-" then break end
            pos = pos + 1
            local r = parseMul()
            if ch == "+" then v = v + r else v = v - r end
        end
        return v
    end
    parseXor = function()
        local v = parseAdd()
        while true do
            skip()
            if string.sub(expr, pos, pos) ~= "^" then break end
            pos = pos + 1
            v = xorInt(v, parseAdd())
        end
        return v
    end
    return math.floor(parseXor())
end

local function parseKeyArray(dec)
    local start = string.find(dec, "=[", 1, true)
    if not start then return nil end
    local i = start + 2
    local j, depth = i, 1
    while j <= #dec do
        local ch = string.sub(dec, j, j)
        if ch == "[" then
            depth = depth + 1
        elseif ch == "]" then
            depth = depth - 1
            if depth == 0 then break end
        end
        j = j + 1
    end
    if depth ~= 0 then return nil end
    local inner = string.sub(dec, i, j - 1)
    local keys, cur, pdepth = {}, {}, 0
    local function flush()
        local expr = table.concat(cur)
        if expr ~= "" then keys[#keys + 1] = parseIntExpr(expr) % 256 end
        cur = {}
    end
    for k = 1, #inner do
        local ch = string.sub(inner, k, k)
        if ch == "(" then
            pdepth = pdepth + 1
            cur[#cur + 1] = ch
        elseif ch == ")" then
            pdepth = pdepth - 1
            cur[#cur + 1] = ch
        elseif ch == "," and pdepth == 0 then
            flush()
        else
            cur[#cur + 1] = ch
        end
    end
    flush()
    if #keys == 0 then return nil end
    return keys
end

-- Concatenates adjacent string literals assigned to a variable:
-- var X="aaa"+"bbb",... -> "aaabbb".
local function parseConcatStrings(src, var)
    local vpos = string.find(src, var, 1, true)
    if not vpos then return nil end
    local epos = string.find(src, "=", vpos + #var, true)
    if not epos then return nil end
    local pos = epos + 1
    local parts = {}
    while true do
        while pos <= #src and string.match(string.sub(src, pos, pos), "%s") do pos = pos + 1 end
        if string.sub(src, pos, pos) ~= '"' then break end
        local q2 = string.find(src, '"', pos + 1, true)
        if not q2 then return nil end
        parts[#parts + 1] = string.sub(src, pos + 1, q2 - 1)
        pos = q2 + 1
        while pos <= #src and string.match(string.sub(src, pos, pos), "%s") do pos = pos + 1 end
        if string.sub(src, pos, pos) ~= "+" then break end
        pos = pos + 1
    end
    if #parts == 0 then return nil end
    return table.concat(parts)
end

local function decoderSlice(js)
    local st = string.find(js, "=function(", 1, true)
    if not st then return nil end
    local _, en = string.find(js, "return%s+[%w_$]+%s*;%s*}%s*;", st)
    if en then return string.sub(js, st, en) end
    return string.sub(js, st)
end

local function decodeLcg(payload, dec)
    local seed = tonumber(string.match(dec, "=%s*(%d+)%s*>>>%s*0"))
    local mult = tonumber(string.match(dec, "Math%.imul%s*%(%s*[%w_$]+%s*,%s*(%d+)%s*%)"))
    local inc = tonumber(string.match(dec, "%+%s*(%d+)%s*%)%s*>>>%s*0"))
    local shift = tonumber(string.match(dec, ">>>%s*(%d+)%s*%)%s*&%s*255"))
    local sign, sub = string.match(dec, "&%s*255%s*%)+%s*([%+%-])%s*(%d+)%s*%+%s*256")
    if not (seed and mult and inc and shift and sign and sub) then return nil end
    sub = tonumber(sub)
    local raw = base64_decode_bytes(payload)
    if not raw then return nil end
    local out = {}
    local state = seed
    local div = 2 ^ shift
    for i = 1, #raw do
        state = lcgNext(state, mult, inc)
        local key = math.floor(state / div) % 256
        local v = xorInt(string.byte(raw, i), key)
        if sign == "-" then v = (v - sub) % 256 else v = (v + sub) % 256 end
        out[i] = string.char(v)
    end
    return table.concat(out)
end

local function decodeRc4(payload, dec)
    local keys = parseKeyArray(dec)
    if not keys then return nil end
    local raw = base64_decode_bytes(payload)
    if not raw then return nil end
    local S = {}
    for i = 0, 255 do S[i] = i end
    local j = 0
    for i = 0, 255 do
        j = (j + S[i] + keys[(i % #keys) + 1]) % 256
        S[i], S[j] = S[j], S[i]
    end
    local ii, jj = 0, 0
    local out = {}
    for i = 1, #raw do
        ii = (ii + 1) % 256
        jj = (jj + S[ii]) % 256
        S[ii], S[jj] = S[jj], S[ii]
        local k = S[(S[ii] + S[jj]) % 256]
        out[i] = string.char(xorInt(string.byte(raw, i), k))
    end
    return table.concat(out)
end

local function decodeRotate(payload, dec)
    local keys = parseKeyArray(dec)
    local R = tonumber(string.match(dec, ">>>%s*(%d+)%s*%)%s*|"))
    if not keys or not R then return nil end
    local data = payload
    if string.find(dec, ".reverse()", 1, true) then data = string.reverse(data) end
    local raw = base64_decode_bytes(data)
    if not raw then return nil end
    local L = 8 - R
    local div = 2 ^ R
    local mul = 2 ^ L
    local out = {}
    for i = 1, #raw do
        local b = string.byte(raw, i)
        local v = (math.floor(b / div) + b * mul) % 256
        out[i] = string.char(xorInt(v, keys[((i - 1) % #keys) + 1]))
    end
    return table.concat(out)
end

local function decodeRolling(payload, dec)
    local keys = parseKeyArray(dec)
    local ivar, M, ovar = string.match(dec,
        "%(%s*([%w_$]+)%s*%*%s*(%d+)%s*%+%s*([%w_$]+)%s*%)%s*&%s*255")
    if not (keys and ivar and M and ovar) then return nil end
    M = tonumber(M)
    local off = tonumber(string.match(dec, ovar .. "%s*=%s*(%d+)"))
    if not off then return nil end
    local data = payload
    if string.find(dec, ".reverse()", 1, true) then data = string.reverse(data) end
    local raw = base64_decode_bytes(data)
    if not raw then return nil end
    local out = {}
    local offset = off
    for i = 0, #raw - 1 do
        local orig = string.byte(raw, i + 1)
        local v = xorInt(xorInt(orig, keys[(i % #keys) + 1]), (i * M + offset) % 256)
        out[i + 1] = string.char(v)
        offset = orig
    end
    return table.concat(out)
end

local function decodeCustomB64(payload, dec)
    local alphaVar = string.match(dec, "var%s+[%w_$]+%s*=%s*([%w_$]+)%.indexOf%(")
    if not alphaVar then return nil end
    local alpha = parseConcatStrings(dec, alphaVar)
    local keys = parseKeyArray(dec)
    local M, B = string.match(dec, "%(%s*[%w_$]+%s*%*%s*(%d+)%s*%+%s*(%d+)%s*%)%s*&%s*255")
    if not (alpha and #alpha == 64 and keys and M and B) then return nil end
    M, B = tonumber(M), tonumber(B)
    local idx = {}
    for i = 1, #alpha do idx[string.sub(alpha, i, i)] = i - 1 end
    local bytes = {}
    local p, n = 1, #payload
    while p <= n do
        local a = idx[string.sub(payload, p, p)]
        local b = idx[string.sub(payload, p + 1, p + 1)]
        local cc = string.sub(payload, p + 2, p + 2)
        local dd = string.sub(payload, p + 3, p + 3)
        p = p + 4
        if not a or not b then return nil end
        local ci = (cc == "=") and -1 or (idx[cc] or -1)
        local di = (dd == "=") and -1 or (idx[dd] or -1)
        local packed = a * 262144 + b * 4096 + (ci < 0 and 0 or ci) * 64 + (di < 0 and 0 or di)
        bytes[#bytes + 1] = math.floor(packed / 65536) % 256
        if ci >= 0 then bytes[#bytes + 1] = math.floor(packed / 256) % 256 end
        if di >= 0 then bytes[#bytes + 1] = packed % 256 end
    end
    if string.find(dec, "length-1-", 1, true) then
        local rev = {}
        for i = 1, #bytes do rev[i] = bytes[#bytes + 1 - i] end
        bytes = rev
    end
    local out = {}
    for i = 1, #bytes do
        local v = xorInt(xorInt(bytes[i], keys[((i - 1) % #keys) + 1]), ((i - 1) * M + B) % 256)
        out[i] = string.char(v)
    end
    return table.concat(out)
end

local function decodeObfuscated(payload, js)
    local dec = decoderSlice(js)
    if not dec then return nil end
    if string.find(dec, "<<18", 1, true) then
        return decodeCustomB64(payload, dec)
    elseif string.find(dec, "<256", 1, true) then
        return decodeRc4(payload, dec)
    elseif string.find(dec, "Math.imul", 1, true) then
        return decodeLcg(payload, dec)
    elseif string.find(dec, ">>>", 1, true) and string.find(dec, "<<", 1, true) then
        return decodeRotate(payload, dec)
    elseif string.find(dec, "charCodeAt", 1, true) and string.find(dec, "&255", 1, true) then
        return decodeRolling(payload, dec)
    end
    log_error("wcshuba: unknown obfuscation template")
    return nil
end

-- Pulls the payload (data-* attribute value + trailing base64 segments) and
-- the inline decoder script out of a page body.
local function extractObfuscated(body)
    if type(body) ~= "string" then return nil end
    for _, sc in ipairs(html_select(body, "script")) do
        -- Ksoup's Element.text() skips script DataNodes; .html carries the code.
        local js = sc.html or ""
        if js ~= "" and string.find(js, "getAttribute", 1, true) and string.find(js, ".join", 1, true) then
            local attr = string.match(js, 'getAttribute%("([^"]+)"%)')
            if attr then
                local needle = attr .. '="'
                local aStart = string.find(body, needle, 1, true)
                local gPos = string.find(js, 'getAttribute("' .. attr .. '")', 1, true)
                local arrStart = gPos and string.find(js, "+[", gPos, true)
                local arrEnd = arrStart and string.find(js, "].join", arrStart, true)
                if aStart and arrStart and arrEnd then
                    local vStart = aStart + #needle
                    local vEnd = string.find(body, '"', vStart, true)
                    if vEnd then
                        local payload = string.sub(body, vStart, vEnd - 1)
                        local arr = string.sub(js, arrStart + 1, arrEnd)
                        for seg in string.gmatch(arr, '"([^"]*)"') do payload = payload .. seg end
                        return payload, js
                    end
                end
            end
        end
    end
    return nil
end

-- ── WAF handshake ───────────────────────────────────────────────────────────
-- The challenge page loads /huadong_*.js; its verify URL is per-page:
--   /<hash>_yanzheng_huadong.php?type=T&key=K&value=md5hex(stringtoHex(V))
-- stringtoHex concatenates decimal (charCode + 1) for each char of V.

local function isCaptcha(body)
    return type(body) == "string" and string.find(body, "人机身份验证", 1, true) ~= nil
end

local function md5Hex(str)
    local digest = md5(str)
    local out = {}
    for i = 1, #digest do out[i] = string.format("%02x", string.byte(digest, i)) end
    return table.concat(out)
end

local function stringToHexJava(str)
    local out = {}
    for i = 1, #str do out[i] = tostring(string.byte(str, i) + 1) end
    return table.concat(out)
end

-- The client stores response cookies itself; the explicit set_cookies is a
-- fallback for clients that strip Set-Cookie from r.headers.
local function solveWaf(challengeBody)
    ensureEngine()
    sleep(300)
    local challenge = challengeBody
    if not isCaptcha(challenge) then
        local cr = http_get(baseUrl)
        if cr.success and isCaptcha(cr.body) then challenge = cr.body end
    end
    if not isCaptcha(challenge) then
        log_error("wcshuba: WAF solve failed: no challenge page")
        return false
    end
    local scriptPath = string.match(challenge, 'src="(/huadong_[^"]+)"')
    if not scriptPath then
        log_error("wcshuba: WAF solve failed: challenge script not found")
        return false
    end
    local sr = http_get(absUrl(scriptPath))
    if not sr.success or type(sr.body) ~= "string" then
        log_error("wcshuba: WAF script fetch failed (HTTP " .. tostring(sr.code) .. ")")
        return false
    end
    local js = sr.body
    local verifyPath, typ = string.match(js, '"(/[^"]*yanzheng_huadong%.php)%?type=([^&"]+)')
    local key = string.match(js, ',key="([^"]+)"')
    local value = string.match(js, ',value="([^"]+)"')
    if not (verifyPath and typ and key and value) then
        log_error("wcshuba: WAF solve failed: verify params not found")
        return false
    end
    local digest = md5Hex(stringToHexJava(value))
    local verifyUrl = absUrl(verifyPath) .. "?type=" .. typ ..
        "&key=" .. key .. "&value=" .. digest
    local r = http_get(verifyUrl)
    if not r.success then
        log_error("wcshuba: WAF solve failed (HTTP " .. tostring(r.code) .. ")")
        return false
    end
    local sc = r.headers and (r.headers["set-cookie"] or r.headers["Set-Cookie"])
    if type(sc) == "table" then sc = sc[1] end
    local name, val = string.match(sc or "", "^%s*([^=;%s]+)=([^;]*)")
    if name and val and val ~= "" then
        set_cookies(baseUrl, { [name] = val })
    end
    return true
end

-- The site IP-bans bursts with a long 520 stretch (measured: one run of a few
-- simultaneous requests ended in >15 min of 520 for every path). Keep the pace
-- of a human reader and solve at most once per minute — an expired cookie is
-- the only legit reason to knock on the verify endpoint again.
local _cache = {}
local _lastSolve = -60000

local function nowMs()
    if type(os_time) == "function" then return os_time() end
    return os.time() * 1000
end

-- "too many requests, wait 30 seconds" after ~15 chapter pages; the core
-- retries 429 itself but caps Retry-After at 5 s, so wait it out here.
local RATE_LIMIT_WAIT_MS = 30000

-- Re-run the WAF handshake at most once a minute (an expired cookie is the
-- only legit reason); otherwise give the cookie a moment to land.
local function ensureWaf(challengeBody)
    if nowMs() - _lastSolve > 60000 then
        _lastSolve = nowMs()
        solveWaf(challengeBody)
    else
        sleep(600)
    end
end

local function request(url)
    sleep(300)
    local r = http_get(url)
    if r.code == 429 then
        sleep(RATE_LIMIT_WAIT_MS)
        r = http_get(url)
    end
    if not r.success or isCaptcha(r.body) then
        ensureWaf(r.body)
        r = http_get(url)
    end
    if not r.success or isCaptcha(r.body) then
        log_error("wcshuba: GET failed (HTTP " .. tostring(r.code) .. ") " .. url)
        return nil
    end
    return r.body
end

-- Chapter-list pages go in bursts (same rhythm as en/novelfull.lua): the site
-- starts answering 429 after ~15 page requests in a row, so 5 per batch with a
-- pause between batches, and one retry of a failed batch after the wait.
local BURST_CHUNK  = 5
local BURST_GAP_MS = 1000

local function fetchChunk(urls)
    sleep(300)
    local rs = http_get_batch(urls)
    local bad, limited, captchaBody = false, false, nil
    for _, r in ipairs(rs) do
        if r.code == 429 then limited = true end
        if isCaptcha(r.body) then captchaBody = captchaBody or r.body end
        if not r.success or isCaptcha(r.body) then bad = true end
    end
    if bad then
        if limited then sleep(RATE_LIMIT_WAIT_MS) else ensureWaf(captchaBody) end
        rs = http_get_batch(urls)
    end
    local bodies = {}
    for i, r in ipairs(rs) do
        if r.success and not isCaptcha(r.body) then bodies[i] = r.body end
    end
    return bodies
end

local function getPage(url)
    local cached = _cache[url]
    if cached then return cached end
    local body = request(url)
    if body then _cache[url] = body end
    return body
end

-- "下一页" in the pagination markup is absent on the last page.
local function hasNextPage(body)
    return type(body) == "string" and string.find(body, 'title="下一页"', 1, true) ~= nil
end

-- Catalog/search cards are <article class="book-item"> blocks.
local function itemsFrom(body)
    local items, seen = {}, {}
    for _, art in ipairs(html_select(body, "article.book-item")) do
        local a = html_select_first(art.html, ".book-name a")
        if not a then a = html_select_first(art.html, "a.book-cover") end
        if a then
            local url = absUrl(a.href)
            if url ~= "" and not seen[url] then
                local title = string_clean(a.text)
                if title == "" then title = string_clean(a.title or "") end
                if title == "" then
                    title = string_clean(html_attr(art.html, ".book-name a", "title"))
                end
                if title ~= "" then
                    seen[url] = true
                    local cover = html_attr(art.html, ".book-cover img", "src")
                    if cover == "" then
                        cover = html_attr(art.html, ".book-cover img", "data-original")
                    end
                    if string.find(cover, "nocover", 1, true) then cover = "" end
                    table.insert(items, {
                        title = title,
                        url   = url,
                        cover = absUrl(cover),
                    })
                end
            end
        end
    end
    return items
end

-- ── Catalog ─────────────────────────────────────────────────────────────────

function getCatalogList(index)
    local page = LIB("catalog").nextIndex(index)
    local url
    if page == 1 then
        url = baseUrl .. "sort/"
    else
        url = baseUrl .. "sort/" .. tostring(page) .. ".html"
    end

    local body = getPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = itemsFrom(body), hasNext = hasNextPage(body) }
end

-- ── Search ──────────────────────────────────────────────────────────────────

-- The site rate-limits searches to one per 2 seconds and answers the burst
-- with a small HTTP 200 alert page ("搜索间隔: 2 秒") instead of results. The
-- server signals the window with a short-lived ss_search_delay cookie; clients
-- that ignore cookie expiry (the tester does) keep sending it and get alert
-- pages forever, so pace the wait here and omit that one cookie.
local function searchPage(url)
    local cookies = get_cookies(baseUrl)
    if type(cookies) == "table" and cookies["ss_search_delay"] ~= nil then
        sleep(2100)
        local parts = {}
        for k, v in pairs(cookies) do
            if k ~= "ss_search_delay" then parts[#parts + 1] = tostring(k) .. "=" .. tostring(v) end
        end
        sleep(300)
        local r = http_get(url, { headers = { ["Cookie"] = table.concat(parts, "; ") } })
        if r.success and not isCaptcha(r.body) then
            _cache[url] = r.body
            return r.body
        end
    end
    local body = getPage(url)
    if body and string.find(body, "搜索间隔", 1, true) then
        _cache[url] = nil
        sleep(2500)
        body = request(url)
        if body then _cache[url] = body end
    end
    return body
end

function getCatalogSearch(index, query)
    local page = LIB("catalog").nextIndex(index)
    local q = LIB("catalog").urlEncode(query or "")
    local url
    if page == 1 then
        url = baseUrl .. "search/?searchkey=" .. q
    else
        url = baseUrl .. "search/" .. tostring(page) .. "?searchkey=" .. q
    end

    local body = searchPage(url)
    if not body then return { items = {}, hasNext = false } end
    return { items = itemsFrom(body), hasNext = hasNextPage(body) }
end

-- ── Book details ────────────────────────────────────────────────────────────

function getBookTitle(bookUrl)
    local body = getPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, "h1.hero-title")
    if el then
        local title = string_clean(el.text)
        if title ~= "" then return title end
    end
    return nil
end

local function heroSubText(bookUrl)
    local body = getPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".hero-sub")
    if not el then return nil end
    return html_text(el.html)
end

-- Byte-based Lua patterns cannot put a multibyte char in [...], so match
-- the full-width colon and the ASCII colon separately.
local function matchAfterColon(text, label, capturePat)
    return string.match(text, label .. "：%s*" .. capturePat)
        or string.match(text, label .. ":%s*" .. capturePat)
end

function getBookAuthor(bookUrl)
    local body = getPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, '.hero-sub a[href*="/author/"]')
    if el then
        local name = string_clean(el.text)
        if name ~= "" then return name end
    end
    local text = heroSubText(bookUrl)
    if not text then return nil end
    local author = matchAfterColon(text, "作者", "([^%s]+)")
    if not author then return nil end
    author = string_clean(author)
    if author == "" then return nil end
    return author
end

function getBookCoverImageUrl(bookUrl)
    local body = getPage(bookUrl)
    if not body then return nil end
    local src = html_attr(body, ".hero-cover img", "src")
    if src == "" then src = html_attr(body, "meta[property='og:image']", "content") end
    if src == "" or string.find(src, "nocover", 1, true) then return nil end
    return absUrl(src)
end

function getBookDescription(bookUrl)
    local body = getPage(bookUrl)
    if not body then return nil end
    local el = html_select_first(body, ".intro-box")
    if not el then return nil end
    local text = html_text(el.html)
    local desc = string.gsub(text, "^%s*簡介：%s*", "")
    desc = string.gsub(desc, "^%s*簡介:%s*", "")
    desc = string_trim(desc)
    if desc == "" then return nil end
    return desc
end

function getBookGenres(bookUrl)
    local body = getPage(bookUrl)
    if not body then return nil end
    return LIB("meta").collectGenres(html_select(body, ".hero-tags a.badge"), { clean = true })
end

-- ".hero-sub" holds "作者：… 分類：… 狀態：連載 77萬字 更新：54分鐘前".
function getBookStatus(bookUrl)
    local text = heroSubText(bookUrl)
    if not text then return nil end
    local status = matchAfterColon(text, "狀態", "([^%s]+)")
    if not status then return nil end
    status = string_clean(status)
    if status == "" then return nil end
    return status
end

local function relativeDateCn(text)
    local date = matchAfterColon(text, "更新", "(%d%d%d%d%-%d%d%-%d%d)")
    if date then return date end
    local rel = matchAfterColon(text, "更新", "([^%s]+)")
    if not rel then return nil end
    if string.find(rel, "剛剛", 1, true) then
        local ok, t = pcall(os.time)
        if not ok then return nil end
        return os.date("%Y-%m-%d", t)
    end
    local n, unit = string.match(rel, "(%d+)%s*([^%d]+)%s*前")
    if not n or not unit then return nil end
    n = tonumber(n)
    if not n then return nil end
    local secs
    if string.find(unit, "秒", 1, true) then secs = 1
    elseif string.find(unit, "分", 1, true) then secs = 60
    elseif string.find(unit, "時", 1, true) then secs = 3600
    elseif string.find(unit, "天", 1, true) or string.find(unit, "日", 1, true) then secs = 86400
    elseif string.find(unit, "週", 1, true) or string.find(unit, "周", 1, true) then secs = 604800
    elseif string.find(unit, "月", 1, true) then secs = 2592000
    elseif string.find(unit, "年", 1, true) then secs = 31536000
    end
    if not secs then return nil end
    local ok, t = pcall(os.time)
    if not ok then return nil end
    return os.date("%Y-%m-%d", t - n * secs)
end

function getBookLastUpdate(bookUrl)
    local text = heroSubText(bookUrl)
    if not text then return nil end
    return relativeDateCn(text)
end

-- ── Chapter list ────────────────────────────────────────────────────────────
-- Chapter-list pages hide the chapter ids in an encrypted payload; anchors
-- only carry the titles. Decoded lines:
--   1 mode ("1" = accumulated base36 ids, else tab-separated ids)
--   2 URL prefix, 3 URL suffix, 4 ids
--   5 page-1 URL, 6 page-N prefix, 7 page-N suffix
-- The <select> lists one option per page (100 chapters per page).

local function decodeChapterListPage(body)
    local payload, js = extractObfuscated(body)
    if not payload then return nil end
    local text = decodeObfuscated(payload, js)
    if not text then return nil end
    local lines = {}
    for line in (text .. "\n"):gmatch("(.-)\n") do
        lines[#lines + 1] = (string.gsub(line, "\r$", ""))
    end
    if #lines < 4 then return nil end
    local ids = {}
    if lines[1] == "1" then
        local acc = 0
        for part in string.gmatch(lines[4] .. ",", "(.-),") do
            if part ~= "" then
                local v = tonumber(part, 36)
                if not v then return nil end
                acc = acc + v
                ids[#ids + 1] = tostring(acc)
            end
        end
    else
        for part in string.gmatch(lines[4] .. "\t", "(.-)\t") do
            if part ~= "" then ids[#ids + 1] = part end
        end
    end
    local anchors = html_select(body, "ul.chap-grid a")
    local chapters = {}
    for i, a in ipairs(anchors) do
        local id = ids[i]
        if id then
            local url = absUrl(lines[2] .. id .. lines[3])
            if url ~= "" then
                local title = string_clean(a.title or "")
                if title == "" then title = string_clean(a.text) end
                chapters[#chapters + 1] = { title = title, url = url }
            end
        end
    end
    return {
        chapters = chapters,
        pagePrefix = lines[6],
        pageSuffix = lines[7],
    }
end

function getChapterList(bookUrl)
    ensureEngine()
    local id = string.match(bookUrl, "/book/(%d+)")
    if not id then
        log_error("wcshuba: cannot extract book id from " .. bookUrl)
        return {}
    end

    local firstUrl = baseUrl .. "chapterlist/" .. id .. ".html"
    local first = getPage(firstUrl)
    if not first then return {} end

    local decoded = decodeChapterListPage(first)
    if decoded then
        local chapters, seen = {}, {}
        local function append(page)
            if not page then return end
            for _, ch in ipairs(page.chapters) do
                if ch.url ~= "" and not seen[ch.url] then
                    seen[ch.url] = true
                    chapters[#chapters + 1] = ch
                end
            end
        end
        append(decoded)
        local totalPages = 1
        local sel = html_select_first(first, "select")
        if sel then
            local opts = html_select(sel.html, "option")
            if #opts > 1 then totalPages = #opts end
        end
        if totalPages > 1 and type(decoded.pagePrefix) == "string" and decoded.pagePrefix ~= "" then
            local p = 2
            while p <= totalPages do
                local last = math.min(p + BURST_CHUNK - 1, totalPages)
                local urls = {}
                for i = p, last do
                    urls[#urls + 1] = absUrl(decoded.pagePrefix .. tostring(i) .. decoded.pageSuffix)
                end
                local got = fetchChunk(urls)
                for i = 1, #urls do
                    if got[i] then append(decodeChapterListPage(got[i])) end
                end
                if last < totalPages then sleep(BURST_GAP_MS) end
                p = last + 1
            end
        end
        return chapters
    end

    -- Legacy plain markup fallback.
    local pages, seenPage = {}, {}
    for opt in string.gmatch(first, '<option value="(/chapterlist/[^"]+)"') do
        if not seenPage[opt] then
            seenPage[opt] = true
            table.insert(pages, opt)
        end
    end
    if #pages == 0 then pages = { "/chapterlist/" .. id .. ".html" } end

    local bodies = { first }
    local p = 2
    while p <= #pages do
        local last = math.min(p + BURST_CHUNK - 1, #pages)
        local urls = {}
        for i = p, last do urls[#urls + 1] = absUrl(pages[i]) end
        local got = fetchChunk(urls)
        for i = 1, #urls do
            if got[i] then table.insert(bodies, got[i]) end
        end
        if last < #pages then sleep(BURST_GAP_MS) end
        p = last + 1
    end

    local chapters, seen = {}, {}
    for _, body in ipairs(bodies) do
        for _, a in ipairs(html_select(body, 'a[rel="chapter"]')) do
            local url = absUrl(a.href)
            if url ~= "" and not seen[url] then
                seen[url] = true
                table.insert(chapters, { title = string_clean(a.text), url = url })
            end
        end
    end
    return chapters
end

-- ── Hash for updates ───────────────────────────────────────────────────────

function getChapterListHash(bookUrl)
    -- Uncached fetch (see request) so a new chapter always changes the hash.
    local body = request(bookUrl)
    if not body then return nil end
    local a = html_select_first(body, "ul.chap-grid a")
    if not a then return nil end
    local url = absUrl(a.href)
    if url ~= "" then return url end
    local title = string_clean(a.title or a.text or "")
    if title ~= "" then return title end
    return nil
end

-- ── Chapter text ────────────────────────────────────────────────────────────

local function textFromHtml(html)
    if type(html) ~= "string" or html == "" then return nil end
    local cleaned = html_remove(html, "script", "style", "ins", "iframe", "nav", "#play")
    local el = html_select_first(cleaned, "#booktxt")
    if not el then el = html_select_first(cleaned, "#content") end
    if not el then return nil end
    return LIB("content").standardTransforms(html_text(el.html), { domain = baseUrl, lang = "zh" })
end

function getChapterText(html, url)
    ensureEngine()
    local body = html
    -- The engine's own fetch may land on the WAF page before the cookie exists.
    if body == nil or body == "" or isCaptcha(body) then
        body = getPage(url)
    end
    if not body then return "" end

    local payload, js = extractObfuscated(body)
    if payload then
        local decoded = decodeObfuscated(payload, js)
        if decoded then
            local ok, data = pcall(json_parse, decoded)
            if ok and type(data) == "table" and type(data.c) == "table" and type(data.o) == "table" then
                local parts = {}
                for _, idx in ipairs(data.o) do
                    local n = tonumber(idx)
                    if n then
                        local chunk = data.c[math.floor(n) + 1]
                        if type(chunk) == "string" then parts[#parts + 1] = chunk end
                    end
                end
                local contentHtml = table.concat(parts)
                if contentHtml ~= "" then
                    local cleaned = html_remove(contentHtml, "script", "style")
                    local text = LIB("content").standardTransforms(html_text(cleaned), {
                        domain = baseUrl, lang = "zh",
                    })
                    if text and text ~= "" then return text end
                end
            end
        end
    end

    -- Last resort: let a WebView run the page script and read its DOM.
    if type(webview_capture) == "function" and type(url) == "string" and url ~= "" then
        local ok, cap = pcall(webview_capture, url, { timeout = 20000, capture = false })
        if ok and type(cap) == "table" and type(cap.html) == "string" then
            local text = textFromHtml(cap.html)
            if text and text ~= "" then return text end
        end
    end

    -- Plain extraction fallback (old markup / plain pages).
    local text = textFromHtml(body)
    if text then return text end
    return ""
end
