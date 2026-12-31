-- =====================================================================
-- Lib: vidhigh (odvidhide.com -> vidhigh-stream.com / vidhigh-*.com).
--   1. AES-128-CBC/PKCS7 encrypt(slug) with key/iv from player JS:
--      keyHex = first 32 chars of hex(codepoint) over keyChars;
--      ivHex  = first 32 chars of saltHex .. hex(utf8(hostname)) (0-padded);
--      key/salt are refreshed from the live embed JS via refreshKeys();
--      current constants are fallback only
--      (key 1d54a1d53c1d56e1d6811d53c1d6831d,
--       salt 1f5101f5dd1f5111f6aa1f6e126a1 -> ...766 for vidhigh-stream.com).
--   2. GET https://<host>/api/stream/tracking?c=<hex>&transport=body
--      -> 204 with XCTRACK hex in headers["x-tracking"] (array) or JSON
--      .tracking; decrypt AES-128-CBC -> JSON .stream.{hls,tiktok,tiktok_alt}.
--   3. Sources: stream.hls, then tiktok, tiktok_alt; mime="hls",
--      Referer="https://<host>/".
-- Pure Lua AES-128 encrypt for the request; engine aes_decrypt for response
-- (ciphertext hex -> base64, key/iv raw bytes).
-- Loaded via require_lib("vidhigh"); uses engine aes_decrypt, json_parse.
-- =====================================================================
local version = "1.0.0"

local M = {}

-- Fallback constants (current values; primary source is the live JS bundle).
local KEY_HEX  = "1d54a1d53c1d56e1d6811d53c1d6831d"
local IV_SALT  = "1f5101f5dd1f5111f6aa1f6e126a1"
local keyCache = {}

M.KEY_HEX = KEY_HEX

local SBOX_HEX =
    "637c777bf26b6fc53001672bfed7ab76ca82c97dfa5947f0add4a2af9ca472c0" ..
    "b7fd9326363ff7cc34a5e5f171d8311504c723c31896059a071280e2eb27b275" ..
    "09832c1a1b6e5aa0523bd6b329e32f8453d100ed20fcb15b6acbbe394a4c58cf" ..
    "d0efaafb434d338545f9027f503c9fa851a3408f929d38f5bcb6da2110fff3d2" ..
    "cd0c13ec5f974417c4a77e3d645d197360814fdc222a908846eeb814de5e0bdb" ..
    "e0323a0a4906245cc2d3ac629195e479e7c8376d8dd54ea96c56f4ea657aae08" ..
    "ba78252e1ca6b4c6e8dd741f4bbd8b8a703eb5664803f60e613557b986c11d9e" ..
    "e1f8981169d98e949b1e87e9ce5528df8ca1890dbfe6426841992d0fb054bb16"

local SBOX = {}
for i = 1, 256 do
    SBOX[i] = tonumber(SBOX_HEX:sub((i - 1) * 2 + 1, i * 2), 16)
end

local RCON = { 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36 }

local function bxor8(a, b)
    local r, p = 0, 1
    for _ = 1, 8 do
        local ab, bb = a % 2, b % 2
        if ab ~= bb then r = r + p end
        a = math.floor(a / 2)
        b = math.floor(b / 2)
        p = p * 2
    end
    return r
end

local function xtime(x)
    local hi = math.floor(x / 128)
    local y = (x * 2) % 256
    if hi == 1 then y = bxor8(y, 0x1b) end
    return y
end

local function hexToBytes(hex)
    local out = {}
    for pair in (hex or ""):gmatch("%x%x") do
        out[#out + 1] = string.char(tonumber(pair, 16))
    end
    return table.concat(out)
end

local function hexToByteTable(hex)
    local out = {}
    for pair in (hex or ""):gmatch("%x%x") do
        out[#out + 1] = tonumber(pair, 16)
    end
    return out
end

local B64_ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function hexToBase64(hex)
    local out, i, n = {}, 1, #hex
    while i + 5 <= n do
        local v = tonumber(hex:sub(i, i + 5), 16)
        local a = math.floor(v / 262144) % 64
        local b = math.floor(v / 4096) % 64
        local c = math.floor(v / 64) % 64
        local d = v % 64
        out[#out + 1] = B64_ALPHABET:sub(a + 1, a + 1)
            .. B64_ALPHABET:sub(b + 1, b + 1)
            .. B64_ALPHABET:sub(c + 1, c + 1)
            .. B64_ALPHABET:sub(d + 1, d + 1)
        i = i + 6
    end
    local rest = n - i + 1
    if rest == 2 then
        local v = tonumber(hex:sub(i), 16) * 16
        local a = math.floor(v / 64)
        out[#out + 1] = B64_ALPHABET:sub(a + 1, a + 1)
            .. B64_ALPHABET:sub(v % 64 + 1, v % 64 + 1) .. "=="
    elseif rest == 4 then
        local v = tonumber(hex:sub(i), 16) * 256
        local a = math.floor(v / 262144)
        local b = math.floor(v / 4096) % 64
        local c = math.floor(v / 64) % 64
        out[#out + 1] = B64_ALPHABET:sub(a + 1, a + 1)
            .. B64_ALPHABET:sub(b + 1, b + 1)
            .. B64_ALPHABET:sub(c + 1, c + 1) .. "="
    end
    return table.concat(out)
end

local function expandKey(keyBytes)
    local w = {}
    for i = 1, 4 do
        local off = (i - 1) * 4
        w[i] = { keyBytes[off + 1], keyBytes[off + 2], keyBytes[off + 3], keyBytes[off + 4] }
    end
    for i = 5, 44 do
        local prev = w[i - 1]
        local t = { prev[1], prev[2], prev[3], prev[4] }
        if (i - 1) % 4 == 0 then
            local t0, t1, t2, t3 = t[2], t[3], t[4], t[1]
            t[1] = bxor8(SBOX[t0 + 1], RCON[(i - 1) / 4])
            t[2] = SBOX[t1 + 1]
            t[3] = SBOX[t2 + 1]
            t[4] = SBOX[t3 + 1]
        end
        local wp = w[i - 4]
        w[i] = {
            bxor8(wp[1], t[1]),
            bxor8(wp[2], t[2]),
            bxor8(wp[3], t[3]),
            bxor8(wp[4], t[4]),
        }
    end
    return w
end

local function addRoundKey(s, w, round)
    for c = 0, 3 do
        local word = w[round * 4 + c + 1]
        local base = c * 4
        s[base + 1] = bxor8(s[base + 1], word[1])
        s[base + 2] = bxor8(s[base + 2], word[2])
        s[base + 3] = bxor8(s[base + 3], word[3])
        s[base + 4] = bxor8(s[base + 4], word[4])
    end
end

local function subBytes(s)
    for i = 1, 16 do s[i] = SBOX[s[i] + 1] end
end

local function shiftRows(s)
    local ns = {}
    for r = 0, 3 do
        for c = 0, 3 do
            local srcC = (c + r) % 4
            ns[r + 4 * c + 1] = s[r + 4 * srcC + 1]
        end
    end
    for i = 1, 16 do s[i] = ns[i] end
end

local function mixColumns(s)
    for c = 0, 3 do
        local b = c * 4
        local a0, a1, a2, a3 = s[b + 1], s[b + 2], s[b + 3], s[b + 4]
        local x0, x1, x2, x3 = xtime(a0), xtime(a1), xtime(a2), xtime(a3)
        s[b + 1] = bxor8(bxor8(x0, bxor8(x1, a1)), bxor8(a2, a3))
        s[b + 2] = bxor8(bxor8(a0, x1), bxor8(bxor8(x2, a2), a3))
        s[b + 3] = bxor8(bxor8(bxor8(a0, a1), x2), bxor8(x3, a3))
        s[b + 4] = bxor8(bxor8(bxor8(x0, a0), a1), bxor8(a2, x3))
    end
end

local function encryptBlock(block, w)
    local s = {}
    for i = 1, 16 do s[i] = block[i] end
    addRoundKey(s, w, 0)
    for round = 1, 10 do
        subBytes(s)
        shiftRows(s)
        if round < 10 then mixColumns(s) end
        addRoundKey(s, w, round)
    end
    return s
end

local function encryptCbc(plain, key, iv)
    local w = expandKey(key)
    local pad = 16 - (#plain % 16)
    local data = plain .. string.rep(string.char(pad), pad)
    local prev = {}
    for i = 1, 16 do prev[i] = iv[i] end
    local out = {}
    for pos = 1, #data, 16 do
        local block = {}
        for i = 1, 16 do
            block[i] = bxor8(string.byte(data, pos + i - 1), prev[i])
        end
        local enc = encryptBlock(block, w)
        for i = 1, 16 do
            out[#out + 1] = string.char(enc[i])
            prev[i] = enc[i]
        end
    end
    return table.concat(out)
end

local function bytesToHex(s)
    return (s:gsub(".", function(c)
        return string.format("%02x", string.byte(c))
    end))
end

local function hostUtf8Hex(host)
    host = (host or ""):lower()
    local hx = ""
    for i = 1, #host do
        hx = hx .. string.format("%02x", string.byte(host, i))
    end
    return hx
end

local function composeIv(saltHex, host)
    local iv = (saltHex .. hostUtf8Hex(host)):sub(1, 32)
    if #iv < 32 then iv = iv .. string.rep("0", 32 - #iv) end
    return iv
end

local function extractQuotedStrings(text)
    local vals, i, n = {}, 1, #text
    while i <= n do
        local c = text:sub(i, i)
        if c == "'" or c == '"' then
            local q = c
            i = i + 1
            local buf = {}
            while i <= n do
                local cc = text:sub(i, i)
                if cc == "\\" and i + 1 <= n then
                    local nx = text:sub(i + 1, i + 1)
                    if nx == "n" then buf[#buf + 1] = "\n"
                    elseif nx == "r" then buf[#buf + 1] = "\r"
                    elseif nx == "t" then buf[#buf + 1] = "\t"
                    else buf[#buf + 1] = nx end
                    i = i + 2
                elseif cc == q then
                    i = i + 1
                    break
                else
                    buf[#buf + 1] = cc
                    i = i + 1
                end
            end
            vals[#vals + 1] = table.concat(buf)
        else
            i = i + 1
        end
    end
    return vals
end

local function decode3(s, pos)
    local b1, b2, b3 = s:byte(pos), s:byte(pos + 1), s:byte(pos + 2)
    if b1 and b2 and b3 and b1 >= 0xE0 and b1 <= 0xEF then
        return (b1 - 0xE0) * 4096 + (b2 - 0x80) * 64 + (b3 - 0x80)
    end
    return nil
end

-- First Unicode codepoint from a literal UTF-8 string (1-4 bytes) or
-- CESU-8 surrogate pair (engine string conversion may encode astral chars
-- as two 3-byte surrogates); trailing variation selector is ignored.
local function firstCodepoint(s)
    local b1 = s:byte(1)
    if not b1 then return nil end
    if b1 < 0x80 then return b1 end
    local b2 = s:byte(2)
    if b1 >= 0xC2 and b1 <= 0xDF then
        if not b2 then return b1 end
        return (b1 - 0xC0) * 64 + (b2 - 0x80)
    end
    if b1 >= 0xE0 and b1 <= 0xEF then
        local cp = decode3(s, 1)
        if not cp then return b1 end
        if cp >= 0xD800 and cp <= 0xDBFF then
            local low = decode3(s, 4)
            if low and low >= 0xDC00 and low <= 0xDFFF then
                return 0x10000 + (cp - 0xD800) * 1024 + (low - 0xDC00)
            end
        end
        return cp
    end
    local b3, b4 = s:byte(3), s:byte(4)
    if b1 >= 0xF0 and b1 <= 0xF4 then
        if not b2 or not b3 or not b4 then return b1 end
        return (b1 - 0xF0) * 262144 + (b2 - 0x80) * 4096
            + (b3 - 0x80) * 64 + (b4 - 0x80)
    end
    return b1
end

local function codepointsToHex(vals)
    local parts = {}
    for _, value in ipairs(vals) do
        local cp = firstCodepoint(value)
        if cp then parts[#parts + 1] = string.format("%x", cp) end
    end
    return table.concat(parts)
end

local function parseTrackingPath(js)
    if type(js) ~= "string" then return nil end
    if js:find("/api/stream/tracking", 1, true) then return "/api/stream/tracking" end
    if js:find("api\\/stream\\/tracking", 1, true) then return "/api/stream/tracking" end
    local p = js:match('"(/api/[%w_/%-]*stream/tracking)')
    if p then return p end
    return nil
end

local function parseKeyConfig(js)
    if type(js) ~= "string" or js == "" then return nil, "empty JS" end
    local keyRaw = js:match("keyChars%s*[:=]%s*%[([^%]]*)%]")
    local saltRaw = js:match("saltChars%s*[:=]%s*%[([^%]]*)%]")
    if not keyRaw or not saltRaw then
        return nil, "keyChars/saltChars not found in JS"
    end
    local keyVals = extractQuotedStrings(keyRaw)
    local saltVals = extractQuotedStrings(saltRaw)
    if #keyVals == 0 or #saltVals == 0 then
        return nil, "empty keyChars/saltChars"
    end
    local keyHex = codepointsToHex(keyVals):sub(1, 32)
    if #keyHex < 32 then keyHex = keyHex .. string.rep("0", 32 - #keyHex) end
    local saltHex = codepointsToHex(saltVals)
    if keyHex == "" or saltHex == "" then
        return nil, "could not derive key/salt hex"
    end
    return keyHex, saltHex
end

local function normalizedHost(host)
    return tostring(host or ""):lower():gsub(":%d+$", "")
end

-- Fetch/refresh per-host key material from the live embed JS:
-- embed page -> /assets/index-*.js -> keyChars/saltChars arrays.
function M.refreshKeys(host, slug)
    host = normalizedHost(host)
    slug = tostring(slug or ""):gsub("^/+", "")
    if host == "" then return nil, "empty host" end
    local cached = keyCache[host]
    if cached ~= nil then
        if cached.ok then return true end
        return nil, cached.err or "key refresh failed"
    end
    if slug == "" then
        keyCache[host] = { ok = false, err = "no slug" }
        return nil, "no slug"
    end
    local pageUrl = "https://" .. host .. "/" .. slug
    local r = http_get(pageUrl, { timeout = 10000 })
    if not (r and r.success and type(r.body) == "string" and r.body ~= "") then
        keyCache[host] = { ok = false, err = "embed page request failed" }
        return nil, "embed page request failed"
    end
    local body = r.body
    local asset = body:match("/assets/index%-[%w_%-]+%.js")
        or body:match('"j"%s*:%s*"([^"]+%.js)"')
        or body:match('src%s*=%s*"([^"]*/assets/[^"]+%.js)"')
    if not asset then
        keyCache[host] = { ok = false, err = "JS asset not found in embed" }
        return nil, "JS asset not found in embed"
    end
    local assetUrl = asset
    if not assetUrl:find("^https?://") then
        if assetUrl:sub(1, 1) == "/" then
            assetUrl = "https://" .. host .. assetUrl
        else
            assetUrl = "https://" .. host .. "/" .. assetUrl
        end
    end
    local r2 = http_get(assetUrl, { timeout = 12000 })
    if not (r2 and r2.success and type(r2.body) == "string" and r2.body ~= "") then
        keyCache[host] = { ok = false, err = "JS asset request failed" }
        return nil, "JS asset request failed"
    end
    local keyHex, saltOrErr = parseKeyConfig(r2.body)
    if not keyHex then
        keyCache[host] = { ok = false, err = saltOrErr or "parse failed" }
        return nil, saltOrErr or "parse failed"
    end
    local saltHex = saltOrErr
    keyCache[host] = {
        ok = true,
        keyHex = keyHex,
        saltHex = saltHex,
        ivHex = composeIv(saltHex, host),
        trackingPath = parseTrackingPath(r2.body) or "/api/stream/tracking",
    }
    return true
end

local function cachedKeys(host)
    local entry = keyCache[normalizedHost(host)]
    if type(entry) == "table" and entry.ok then return entry end
    return nil
end

local function activeKeyHex(host)
    local entry = cachedKeys(host)
    return entry and entry.keyHex or KEY_HEX
end

local function ivHex(host)
    local entry = cachedKeys(host)
    if entry then return entry.ivHex end
    return composeIv(IV_SALT, host)
end

local function headerFirst(headers, name)
    if type(headers) ~= "table" then return nil end
    local target = name:lower()
    local v = headers[name] or headers[target]
    if v == nil then
        for k, val in pairs(headers) do
            if type(k) == "string" and k:lower() == target then
                v = val
                break
            end
        end
    end
    if type(v) == "table" then return v[1] end
    if type(v) == "string" then return v end
    return nil
end

function M.slugFromUrl(url)
    if type(url) ~= "string" then return nil end
    local path = url:match("^https?://[^/]+([^?#]*)") or ""
    path = path:gsub("/+$", "")
    local slug = path:match("([^/]+)$")
    if slug and slug ~= "" then return slug end
    return nil
end

function M.isVidhighHost(host)
    host = (host or ""):lower()
    return host:find("vidhigh", 1, true) ~= nil
end

function M.ivHex(host)
    return ivHex(host)
end

function M.encryptSlug(slug, host)
    if type(slug) ~= "string" or slug == "" then return nil end
    local key = hexToByteTable(activeKeyHex(host))
    local iv = hexToByteTable(ivHex(host))
    return bytesToHex(encryptCbc(slug, key, iv))
end

function M.trackingUrl(host, slug)
    local c = M.encryptSlug(slug, host)
    if not c then return nil end
    local entry = cachedKeys(host)
    local path = (entry and entry.trackingPath) or "/api/stream/tracking"
    if path:sub(1, 1) ~= "/" then path = "/" .. path end
    return "https://" .. host .. path .. "?c=" .. c .. "&transport=body"
end

function M.trackingHeaders(host, slug)
    return {
        ["Accept"]  = "application/json, text/plain, */*",
        ["Referer"] = "https://" .. host .. "/" .. (slug or ""),
    }
end

function M.headerFirst(headers, name)
    return headerFirst(headers, name)
end

-- Parse tracking response (headers + body) for host -> list of sources
-- { url, label, mime="hls", headers={Referer=...} } or nil + reason.
function M.parseResponse(body, headers, host)
    local hx = headerFirst(headers, "x-tracking")
    if (not hx or hx == "") and type(body) == "string" and body ~= "" then
        local ok, data = pcall(json_parse, body)
        if ok and type(data) == "table" and type(data.tracking) == "string" then
            hx = data.tracking
        end
    end
    if not hx or hx == "" then return nil, "no tracking data in response" end
    hx = hx:gsub("%s", "")
    if #hx == 0 or #hx % 2 ~= 0 or hx:match("[^%x]") then
        return nil, "tracking is not hex"
    end
    local key = hexToBytes(activeKeyHex(host))
    local iv = hexToBytes(ivHex(host))
    local plain = aes_decrypt(hexToBase64(hx), key, iv)
    if type(plain) ~= "string" or plain == "" then
        return nil, "AES decrypt failed"
    end
    local ok, data = pcall(json_parse, plain)
    if not ok or type(data) ~= "table" then
        return nil, "decrypted tracking payload is not JSON"
    end
    local stream = type(data.stream) == "table" and data.stream or {}
    local out, seen = {}, {}
    local base = "https://" .. host
    for _, field in ipairs({ "hls", "tiktok", "tiktok_alt" }) do
        local u = stream[field]
        if type(u) == "string" and u ~= "" then
            if u:sub(1, 2) == "//" then u = "https:" .. u end
            if u:sub(1, 1) == "/" then u = base .. u end
            if u:find("^https?://") and not seen[u] then
                seen[u] = true
                out[#out + 1] = {
                    url = u,
                    label = field,
                    mime = "hls",
                    headers = { ["Referer"] = base .. "/" },
                }
            end
        end
    end
    if #out == 0 then return nil, "stream has no hls/tiktok URLs" end
    return out
end

-- Auto contract for autoresolve: refreshKeys (if needed) + tracking GET as
-- first request; parseResponse decrypts. Only direct vidhigh hosts match;
-- raw odvidhide redirect links need followRedirects probing and stay
-- unresolved. finish receives body + response headers (4th arg), so both
-- JSON body and 204 X-Tracking header answers work; the 204 path is UNVERIFIED live.
local function hostOf(url)
    return normalizedHost((url or ""):match("^https?://([^/?#]+)") or "")
end

M.autoHosts = { "vidhigh" }

M.auto = {
    match = function(url, host)
        local h = (host or ""):lower()
        if M.isVidhighHost(h) then return true end
        return h:find("vidhigh", 1, true) ~= nil
    end,
    plan = function(entry, opts)
        local host = hostOf(entry.url)
        local slug = M.slugFromUrl(entry.url)
        if host == "" or not slug then return nil end
        pcall(M.refreshKeys, host, slug)
        local url = M.trackingUrl(host, slug)
        if not url then return nil end
        return { url = url, headers = M.trackingHeaders(host, slug) }
    end,
    finish = function(body, entry, opts, headers)
        local host = hostOf(entry.url)
        local list = M.parseResponse(body, headers, host)
        if type(list) ~= "table" then return {} end
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = {
                    url = s.url,
                    mime = s.mime or "hls",
                    name = s.label,
                    headers = s.headers or { ["Referer"] = "https://" .. host .. "/" },
                }
            end
        end
        return out
    end,
}

return M
