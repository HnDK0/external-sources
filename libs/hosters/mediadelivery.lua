-- =====================================================================
-- Lib: mediadelivery — Bunny Stream embed (iframe.mediadelivery.net/
--      embed/<lib>/<video>?token=...). Generic scan of page HTML and
--      unpacked JS: .m3u8/.mp4 URLs and playlistUrl/playlist fields.
-- UNVERIFIED: live sample token (detective-conan ep1183) was expired and
-- the embed returned 403; direct parsing could not be confirmed live.
-- Plugin falls back to mime="embed" when resolve() returns nothing.
-- Loaded via require_lib("mediadelivery"); uses engine unpack_packed.
-- =====================================================================
local version = "1.0.0"

local M = {}

-- body (page HTML) + embedUrl -> list { url, mime?, label? } (possibly empty).
function M.resolve(body, embedUrl)
    local out, seen = {}, {}
    if type(body) ~= "string" or body == "" then return out end
    local origin = (embedUrl or ""):match("^(https?://[^/]+)") or ""
    local text = body:gsub("\\/", "/"):gsub("\\u0026", "&")
    if type(unpack_packed) == "function" then
        local ok, un = pcall(unpack_packed, body)
        if ok and type(un) == "string" and un ~= "" then
            text = un:gsub("\\/", "/"):gsub("\\u0026", "&") .. "\n" .. text
        end
    end

    local function add(raw, defaultMime)
        if type(raw) ~= "string" or raw == "" then return end
        local u = raw:gsub("&amp;", "&"):gsub("\\+$", "")
        if u:sub(1, 2) == "//" then
            u = "https:" .. u
        elseif u:sub(1, 1) == "/" and origin ~= "" then
            u = origin .. u
        elseif not u:find("^https?://") then
            return
        end
        if seen[u] then return end
        seen[u] = true
        local low = u:lower()
        local mime = defaultMime
        if low:find("%.m3u8") then
            mime = "hls"
        elseif low:find("%.mp4") then
            mime = "mp4"
        end
        local entry = { url = u, mime = mime }
        if mime then entry.label = mime end
        out[#out + 1] = entry
    end

    for _, key in ipairs({ "playlistUrl", "playlist" }) do
        for _, q in ipairs({ '"', "'" }) do
            local pat = q .. key .. q .. "%s*:%s*" .. q .. "([^" .. q .. "]+)" .. q
            for v in text:gmatch(pat) do add(v, "hls") end
        end
    end
    for u in text:gmatch('https?://[^"\'%s<>\\]+%.m3u8[^"\'%s<>\\]*') do add(u, "hls") end
    for u in text:gmatch('https?://[^"\'%s<>\\]+%.mp4[^"\'%s<>\\]*') do add(u, "mp4") end
    return out
end

M.autoHosts = { "mediadelivery" }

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
        for _, s in ipairs(M.resolve(body, entry.url) or {}) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime, name = s.label, headers = headers }
            end
        end
        return out
    end,
}

return M
