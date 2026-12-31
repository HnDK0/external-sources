-- =====================================================================
-- Lib: youupload — embed page -> direct mp4. Pure decode, no HTTP.
-- Live 2026-12-31 (www.yourupload.com/embed/<id>):
--   <meta property="og:video" content="https://vidcache.net:8161/.../video.mp4">
--   jwplayerOptions = { ... file: 'https://vidcache.net:8161/.../video.mp4' ... }
-- The file answers 302 -> CDN with Range 206 video/mp4 when the request
-- carries a youupload.com Referer (without it: 500).
-- Loaded via require_lib("yourupload"). No dependencies on other libs.
-- =====================================================================
local version = "1.0.0"

local M = {}

local function mimeFor(url)
    if (url or ""):lower():find("%.m3u8") then return "hls" end
    return "mp4"
end

-- body — the embed page HTML -> list { url, mime } (possibly empty).
function M.resolve(body)
    if type(body) ~= "string" or body == "" then return {} end
    local url = nil
    local meta = body:match('<meta[^>]-property="og:video"[^>]->')
        or body:match("<meta[^>]-property='og:video'[^>]->")
    if meta then
        url = meta:match('content="([^"]+)"') or meta:match("content='([^']+)'")
    end
    if type(url) ~= "string" or url == "" then
        url = body:match("file:%s*'([^']+)'") or body:match('file:%s*"([^"]+)"')
    end
    if type(url) ~= "string" or url == "" then return {} end
    url = url:gsub("\\/", "/"):gsub("&amp;", "&")
    if not url:find("^https?://") then return {} end
    return { { url = url, mime = mimeFor(url) } }
end

-- Auto contract for autoresolve: embed page GET + pure decode in resolve().
-- The decoded mp4 answers 500 without a youupload.com Referer (live
-- 2026-12-31), so the stream carries the embed origin as Referer.
M.autoHosts = { "yourupload.com" }

M.auto = {
    plan = function(entry, opts)
        return { url = entry.url }
    end,
    finish = function(body, entry, opts)
        local origin = type(entry.url) == "string" and entry.url:match("^https?://[^/]+") or nil
        local referer = (origin and (origin .. "/")) or "https://www.yourupload.com/"
        local headers = { ["Referer"] = referer }
        local out = {}
        for _, s in ipairs(M.resolve(body) or {}) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime or "mp4", headers = headers }
            end
        end
        return out
    end,
}

return M
