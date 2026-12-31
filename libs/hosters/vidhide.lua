-- =====================================================================
-- Lib: vidhide — vidhide/morencius embed page -> HLS. Pure decode, no HTTP.
-- Live 2026-12-31 (morencius.com/v/ds6v9dwuogb7): the page carries a packed
-- eval(function(p,a,c,k,e,d)…) script that unpacks to
--   var links={"hls2":"…master.m3u8…","hls3":"…master.txt"};
--   jwplayer(…).setup({sources:[{file:links.hls4||links.hls3||links.hls2,type:"hls"}]})
-- Both manifests answer 200 #EXTM3U; segments answer 206 without Referer.
-- Expired embeds answer a page with "File is no longer available" -> {}.
-- Loaded via require_lib("vidhide"); uses engine API unpack_packed
-- ("" when there is no packer).
-- =====================================================================
local version = "1.0.0"

local M = {}

local function addUrl(out, seen, raw)
    if type(raw) ~= "string" or raw == "" then return end
    local u = raw:gsub("\\/", "/"):gsub("&amp;", "&"):gsub("\\u0026", "&")
    if u:sub(1, 2) == "//" then u = "https:" .. u end
    if not u:find("^https?://") then return end
    if seen[u] then return end
    seen[u] = true
    local low = u:lower()
    local mime = "hls"
    if low:find("%.mp4") and not low:find("%.m3u8") then mime = "mp4" end
    out[#out + 1] = { url = u, mime = mime }
end

-- Value of links.<key> in the unpacked player config (quoted or bare key,
-- double or single quotes around the URL).
local function valueAfterKey(text, key)
    local pats = {
        '"' .. key .. '"%s*:%s*"([^"]+)"',
        '"' .. key .. '"%s*:%s*\'([^\']+)\'',
        "'" .. key .. "'%s*:%s*'([^']+)'",
        "'" .. key .. "'%s*:%s*\"([^\"]+)\"",
        key .. '%s*:%s*"([^"]+)"',
        key .. "%s*:%s*'([^']+)'",
    }
    for _, p in ipairs(pats) do
        local v = text:match(p)
        if type(v) == "string" and v ~= "" then return v end
    end
    return nil
end

-- body — the embed page HTML -> list { url, mime="hls" } (possibly empty).
function M.resolve(body)
    local out, seen = {}, {}
    if type(body) ~= "string" or body == "" then return out end
    if body:find("File is no longer available", 1, true) then return out end

    local text = body
    if body:find("p,a,c,k,e,d", 1, true) and type(unpack_packed) == "function" then
        local ok, un = pcall(unpack_packed, body)
        if ok and type(un) == "string" and un ~= "" then text = un .. "\n" .. body end
    end

    -- Player priority: links.hls4 || links.hls3 || links.hls2.
    for _, key in ipairs({ "hls4", "hls3", "hls2" }) do
        addUrl(out, seen, valueAfterKey(text, key))
    end
    if #out == 0 then
        for u in text:gmatch('file%s*:%s*"([^"]+)"') do addUrl(out, seen, u) end
        for u in text:gmatch("file%s*:%s*'([^']+)'") do addUrl(out, seen, u) end
        for u in text:gmatch('"file"%s*:%s*"([^"]+)"') do addUrl(out, seen, u) end
    end
    return out
end

-- Auto contract for autoresolve: embed page GET + packed-JS decode.
-- Covers morencius.com and the vidhide family. vidhidepro.com/v/<slug>
-- answers 404 while the same slug lives on morencius.com/v/<slug>, so
-- vidhidepro.com embeds are rewritten to morencius.com before fetching.
-- Live 2026-12-31: morencius.com/v/ds6v9dwuogb7 -> hls3/hls2 manifests 200
-- #EXTM3U, segments 206 without Referer.
M.autoHosts = { "morencius.com", "vidhide.", "vidhidepro.com" }

-- vidhidepro.com / www.vidhidepro.com -> morencius.com (same path/query/
-- fragment); other hosts unchanged.
local function embedUrl(url)
    if type(url) ~= "string" or url == "" then return url end
    local _, host, rest = url:match("^(https?://)([^/?#]+)(.*)$")
    if not host then return url end
    local hostOnly = host:lower():match("^([^:]+)") or host:lower()
    if hostOnly == "vidhidepro.com" or hostOnly == "www.vidhidepro.com" then
        return "https://morencius.com" .. rest
    end
    return url
end

-- Player priority is links.hls4 || links.hls3 || links.hls2. On Kuramanime
-- (morencius.com, live 2026-12-31) hls4 is a path-relative URL
-- ("/stream/<...>/master.m3u8"), which resolve() drops because it keeps
-- only absolute URLs; resolve it against the embed origin here.
local function relativeHls4(body, baseUrl)
    if type(body) ~= "string" or body == "" then return nil end
    local text = body
    if body:find("p,a,c,k,e,d", 1, true) and type(unpack_packed) == "function" then
        local ok, un = pcall(unpack_packed, body)
        if ok and type(un) == "string" and un ~= "" then text = un end
    end
    local v = text:match('"hls4"%s*:%s*"([^"]+)"') or text:match("'hls4'%s*:%s*'([^']+)'")
    if type(v) ~= "string" or v == "" then return nil end
    v = v:gsub("\\/", "/"):gsub("\\u0026", "&"):gsub("&amp;", "&")
    if v:find("^https?://") then return v end
    if v:sub(1, 2) == "//" then return "https:" .. v end
    local origin = (baseUrl or ""):match("^(https?://[^/?#]+)")
    if not origin then return nil end
    return origin .. (v:sub(1, 1) == "/" and v or ("/" .. v))
end

-- One best stream per mirror: hls4 (absolute or resolved against the embed
-- origin), else the first valid URL from resolve() (hls4->hls3->hls2 order).
M.auto = {
    plan = function(entry, opts)
        return { url = embedUrl(entry.url) }
    end,
    finish = function(body, entry, opts)
        local out = {}
        local function add(url, mime)
            if type(url) ~= "string" or url == "" then return false end
            if not url:find("^https?://") then return false end
            out[1] = { url = url, mime = mime or "hls" }
            return true
        end
        if add(relativeHls4(body, embedUrl(entry.url)), "hls") then return out end
        for _, s in ipairs(M.resolve(body) or {}) do
            if type(s) == "table" and add(s.url, s.mime or "hls") then return out end
        end
        return out
    end,
}

return M
