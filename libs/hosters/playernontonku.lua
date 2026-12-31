-- =====================================================================
-- Lib: playernontonku — playernontonku.my.id/e/<id> packed JS ->
--      links.hlsN -> HLS URLs (all hlsN keys parsed dynamically; prefer
--      hls3, then hls2, then other hlsN). hls4 (relative /stream/...) is
--      intentionally skipped: its playlist serves tiktokcdn ad segments
--      (live 2026-12-28), not video.
-- Loaded via require_lib("playernontonku"); uses engine unpack_packed.
-- =====================================================================
local version = "1.0.0"

local M = {}

local function originOf(url)
    return (url or ""):match("^(https?://[^/]+)") or ""
end

local function absUrl(value, origin)
    if value:sub(1, 2) == "//" then return "https:" .. value end
    if value:find("^https?://") then return value end
    if value:sub(1, 1) == "/" and origin ~= "" then return origin .. value end
    return nil
end

-- Collect every hlsN key from the unpacked links object (key names may
-- change/extra keys appear; do not hardcode an exact key set).
local function collectLinks(text)
    local links = {}
    local patterns = {
        '"(hls%d+)"%s*:%s*"([^"]+)"',
        "'(hls%d+)'%s*:%s*'([^']+)'",
        '"(hls%d+)"%s*:%s*\'([^\']+)\'',
        "'(hls%d+)'%s*:%s*\"([^\"]+)\"",
        '[%s,{](hls%d+)%s*:%s*"([^"]+)"',
        "[%s,{](hls%d+)%s*:%s*'([^']+)'",
    }
    for _, pat in ipairs(patterns) do
        for key, value in text:gmatch(pat) do
            if links[key] == nil and value ~= "" then links[key] = value end
        end
    end
    return links
end

local function hlsNumber(key)
    return tonumber(key:match("hls(%d+)")) or 0
end

-- body -> list { url, label, mime="hls" } or nil + reason.
function M.resolve(body, embedUrl)
    if type(body) ~= "string" or body == "" then return nil, "empty body" end
    local text = body
    if type(unpack_packed) == "function" then
        local ok, un = pcall(unpack_packed, body)
        if ok and type(un) == "string" and un ~= "" then
            text = un .. "\n" .. body
        end
    end
    local origin = originOf(embedUrl)
    local links = collectLinks(text)

    -- Prefer hls3, then hls2, then any other hlsN (numeric desc);
    -- hls4 is always skipped: it serves tiktokcdn ad segments (live 2026-12-28).
    local order, others = {}, {}
    if links.hls3 then order[#order + 1] = "hls3" end
    if links.hls2 then order[#order + 1] = "hls2" end
    for key in pairs(links) do
        if key ~= "hls3" and key ~= "hls2" and key ~= "hls4" then
            others[#others + 1] = key
        end
    end
    table.sort(others, function(a, b)
        local na, nb = hlsNumber(a), hlsNumber(b)
        if na == nb then return a < b end
        return na > nb
    end)
    for _, key in ipairs(others) do order[#order + 1] = key end

    local out, seen = {}, {}
    for _, key in ipairs(order) do
        local url = absUrl(links[key], origin)
        if url and not seen[url] then
            seen[url] = true
            out[#out + 1] = { url = url, label = key, mime = "hls" }
        end
    end
    if #out == 0 then return nil, "no playable hlsN links in packed JS" end
    return out
end

-- Auto contract for autoresolve: embed GET + packed JS parse.
-- UNVERIFIED live via autoresolve.
M.autoHosts = { "playernontonku" }

M.auto = {
    plan = function(entry, opts)
        return { url = entry.url }
    end,
    finish = function(body, entry, opts)
        local list = M.resolve(body, entry.url)
        if type(list) ~= "table" then return {} end
        local origin = (entry.url or ""):match("^(https?://[^/]+)")
        local headers = origin and { ["Referer"] = origin .. "/" } or nil
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime or "hls", name = s.label, headers = headers }
            end
        end
        return out
    end,
}

return M
