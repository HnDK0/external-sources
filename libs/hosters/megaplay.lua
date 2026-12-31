-- =====================================================================
-- Lib: megaplay — megaplay.buzz/stream/<...>/<id>/<type> player.
--   GET https://<host>/stream/getSourcesNew?id=<id>&type=<type>
--       headers: Referer=<embed page>, X-Requested-With: XMLHttpRequest,
--       Accept: application/json
--   JSON .enc is base64url AES-256-CBC ciphertext; key/iv are fetched
--   from https://<host>/lib/app.main.js (DOMAINS_ENC_KEY/DOMAINS_ENC_IV,
--   fallback newclient.min.js trustAesKey/trustAesIv), with current
--   constants as last-resort fallback. Key is zero-padded/truncated to
--   32 bytes, iv to 16. Decrypted JSON .file -> master.m3u8.
-- Verified live on https://megaplay.buzz/stream/s-2/64658/sub.
-- Loaded via require_lib("megaplay"); uses engine aes_decrypt, url_encode,
-- json_parse.
-- =====================================================================
local version = "1.0.0"

local M = {}

-- Fallback constants (last known values; primary source is the site JS).
local FALLBACK_KEY = "i?LMTAx0Q6,:}50U"
local FALLBACK_IV  = "W0;27ToaUpl_P%'c"
local keyCache = {}

local function matchAssigned(body, name)
    local v = body:match(name .. '%s*[:=]%s*"([^"]+)"')
    if v then return v end
    return body:match(name .. "%s*[:=]%s*'([^']+)'")
end

local function matchDefault(body, camel)
    local v = body:match('"' .. camel .. '"[^%]]*%]%s*,%s*"([^"]+)"')
    if v then return v end
    v = body:match("'" .. camel .. "'[^%]]*%]%s*,%s*'([^']+)'")
    if v then return v end
    return matchAssigned(body, camel)
end

-- Fetch AES key/iv from the site JS once per host (success and failure are
-- cached). app.main.js exposes DOMAINS_ENC_KEY/DOMAINS_ENC_IV; if absent,
-- try newclient.min.js defaults trustAesKey/trustAesIv.
function M.fetchKeys(host)
    host = tostring(host or ""):lower():gsub(":%d+$", "")
    if host == "" then return nil, nil, "empty host" end
    local cached = keyCache[host]
    if cached ~= nil then
        if cached.ok then return cached.key, cached.iv end
        return nil, nil, cached.err
    end

    local key, iv = nil, nil
    local r = http_get("https://" .. host .. "/lib/app.main.js", { timeout = 8000 })
    if r and r.success and type(r.body) == "string" and r.body ~= "" then
        local k = matchAssigned(r.body, "DOMAINS_ENC_KEY")
        local v = matchAssigned(r.body, "DOMAINS_ENC_IV")
        if k and v and k ~= "" and v ~= "" then key, iv = k, v end
    end
    if not (key and iv) then
        local r2 = http_get("https://" .. host .. "/lib/newclient.min.js", { timeout = 8000 })
        if r2 and r2.success and type(r2.body) == "string" and r2.body ~= "" then
            local k = matchDefault(r2.body, "trustAesKey")
            local v = matchDefault(r2.body, "trustAesIv")
            if k and v and k ~= "" and v ~= "" then key, iv = k, v end
        end
    end
    if not (key and iv) then
        keyCache[host] = { ok = false, err = "key/iv not found in JS" }
        return nil, nil, "key/iv not found in JS"
    end
    keyCache[host] = { ok = true, key = key, iv = iv }
    return key, iv
end

local function normalizeKey(key)
    if #key < 32 then return key .. string.rep("\0", 32 - #key) end
    if #key > 32 then return key:sub(1, 32) end
    return key
end

local function normalizeIv(iv)
    if #iv < 16 then return iv .. string.rep("\0", 16 - #iv) end
    if #iv > 16 then return iv:sub(1, 16) end
    return iv
end

local function base64UrlToStd(s)
    s = s:gsub("-", "+"):gsub("_", "/")
    local rem = #s % 4
    if rem > 0 then s = s .. string.rep("=", 4 - rem) end
    return s
end

-- embedUrl -> host, id, type (e.g. /stream/s-2/64658/sub -> host, 64658, sub).
function M.parseUrl(embedUrl)
    if type(embedUrl) ~= "string" or embedUrl == "" then
        return nil, nil, nil, "empty embed URL"
    end
    local host = (embedUrl:match("^https?://([^/?#]+)") or ""):lower():gsub(":%d+$", "")
    local path = embedUrl:match("^https?://[^/]+([^?#]*)") or ""
    local segs = {}
    for seg in path:gmatch("[^/]+") do segs[#segs + 1] = seg end
    local streamIdx = nil
    for i, seg in ipairs(segs) do
        if seg == "stream" then streamIdx = i break end
    end
    if not host or host == "" or not streamIdx then
        return nil, nil, nil, "not a megaplay stream URL"
    end
    local type_ = nil
    local last = segs[#segs]
    if last and last ~= "stream" then type_ = last end
    local id = nil
    local limit = math.max(streamIdx + 1, #segs - 3)
    for i = #segs - 1, limit, -1 do
        if segs[i] and segs[i]:match("^%d+$") then id = segs[i] break end
    end
    if not id or not type_ then return nil, nil, nil, "cannot parse id/type" end
    return host, id, type_
end

-- Endpoint path/method name is a public player protocol constant (not a
-- secret); app.main.js exposes only encryption constants, so keep it here.
function M.apiUrl(host, id, type_)
    return "https://" .. host .. "/stream/getSourcesNew?id=" .. url_encode(tostring(id))
        .. "&type=" .. url_encode(tostring(type_))
end

function M.requestHeaders(embedUrl)
    return {
        ["Referer"]          = embedUrl,
        ["X-Requested-With"] = "XMLHttpRequest",
        ["Accept"]           = "application/json",
    }
end

-- Response body -> list { url, mime="hls", headers={Referer=host/} } or nil + reason.
function M.resolveJson(body, host)
    host = type(host) == "string" and host or ""
    if type(body) ~= "string" or body == "" then return nil, "empty response" end
    local ok, data = pcall(json_parse, body)
    if not ok or type(data) ~= "table" then return nil, "invalid JSON" end
    local file = nil
    local enc = type(data.enc) == "string" and data.enc or nil
    if enc and enc ~= "" then
        local key, iv = M.fetchKeys(host)
        if not key then key, iv = FALLBACK_KEY, FALLBACK_IV end
        key, iv = normalizeKey(key), normalizeIv(iv)
        local plain = aes_decrypt(base64UrlToStd(enc), key, iv)
        if type(plain) ~= "string" or plain == "" then
            return nil, "AES decrypt failed"
        end
        local ok2, dec = pcall(json_parse, plain)
        if not ok2 or type(dec) ~= "table" then
            return nil, "decrypted payload is not JSON"
        end
        file = type(dec.file) == "string" and dec.file or nil
    elseif type(data.file) == "string" then
        file = data.file
    end
    if not file or file == "" then return nil, "no file in response" end
    file = file:gsub("\\/", "/")
    if not file:find("^https?://") then return nil, "file is not an absolute URL" end
    return {
        {
            url = file,
            mime = "hls",
            headers = { ["Referer"] = "https://" .. host .. "/" },
        },
    }
end

M.autoHosts = { "megaplay" }

M.auto = {
    plan = function(entry, opts)
        local host, id, typ = M.parseUrl(entry.url)
        if not host or not id or not typ then return nil end
        return {
            url = M.apiUrl(host, id, typ),
            headers = M.requestHeaders(entry.url),
        }
    end,
    finish = function(body, entry, opts)
        local host = (entry.url or ""):match("^https?://([^/?#]+)") or ""
        host = host:lower():gsub(":%d+$", "")
        local list = M.resolveJson(body, host)
        if type(list) ~= "table" then return {} end
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime or "hls", headers = s.headers }
            end
        end
        return out
    end,
}

return M
