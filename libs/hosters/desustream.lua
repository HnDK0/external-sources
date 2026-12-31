-- =====================================================================
-- Lib: desustream — generic direct stream scan for desustream player
-- pages (m3u8/mp4 in HTML, packed-JS unpacked via engine unpack_packed).
-- UNVERIFIED: desustream.info returns CF 403 "blocked" from the dev IP,
-- so direct parsing was not confirmed live; plugin falls back to
-- mime="embed" when resolve() finds nothing.
-- Loaded via require_lib("desustream"); uses engine unpack_packed.
-- =====================================================================
local version = "1.0.0"

local M = {}

local function mimeFor(url)
    local low = (url or ""):lower()
    if low:find("%.m3u8") then return "hls" end
    if low:find("%.mp4") then return "mp4" end
    return nil
end

local function add(out, seen, raw)
    if type(raw) ~= "string" then return end
    local u = raw:gsub("\\/", "/"):gsub("&amp;", "&"):gsub("\\+$", "")
    if not u:find("^https?://") then return end
    local path = (u:match("^[^%?#]+") or u):lower()
    if not (path:find("%.m3u8$") or path:find("%.mp4$")) then return end
    if seen[u] then return end
    seen[u] = true
    out[#out + 1] = { url = u, mime = mimeFor(u) }
end

-- body (page HTML) -> list { url, mime? } (possibly empty).
function M.resolve(body)
    local out, seen = {}, {}
    if type(body) ~= "string" or body == "" then return out end
    local text = body
    if type(unpack_packed) == "function" then
        local ok, un = pcall(unpack_packed, body)
        if ok and type(un) == "string" and un ~= "" then
            text = un .. "\n" .. body
        end
    end
    for u in text:gmatch('https?://[^"\'%s<>\\]+%.m3u8[^"\'%s<>\\]*') do add(out, seen, u) end
    for u in text:gmatch('https?://[^"\'%s<>\\]+%.mp4[^"\'%s<>\\]*') do add(out, seen, u) end
    for u in text:gmatch('file%s*:%s*"([^"]+)"') do add(out, seen, u) end
    for u in text:gmatch("file%s*:%s*'([^']+)'") do add(out, seen, u) end
    for u in text:gmatch('"file"%s*:%s*"([^"]+)"') do add(out, seen, u) end
    return out
end

function M.embedSource(embedUrl, referer)
    return {
        url = embedUrl,
        mime = "embed",
        quality = "Desustream",
        headers = { ["Referer"] = referer },
    }
end

M.autoHosts = { "desustream" }

M.auto = {
    plan = function(entry, opts)
        return { url = entry.url }
    end,
    finish = function(body, entry, opts)
        local headers = nil
        if type(opts) == "table" and type(opts.referer) == "string" and opts.referer ~= "" then
            headers = { ["Referer"] = opts.referer }
        end
        local out = {}
        for _, s in ipairs(M.resolve(body) or {}) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime, headers = headers }
            end
        end
        return out
    end,
}

return M
