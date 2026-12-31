-- =====================================================================
-- Lib: rpmpub — RPM public player embeds (https://<host>/#<hash>) resolve
--      via GET /api/public/resolve?file1=<hash>&host=<host> with
--      X-Forwarded-Host + Referer headers; JSON { ok, url, error }.
--      The API path comes from the live player HTML (public protocol
--      constant; no crypto key here). Plugin does HTTP; lib builds
--      URL/headers and parses JSON.
-- Loaded via require_lib("rpmpub"); uses engine url_encode, json_parse.
-- Live 2026-12-31 (kurama.rpmvip.com/#ngqj3): API answers 404
-- {"ok":false,"error":"not found"} — resolveJson returns nil + reason so
-- the caller falls back to unresolved/embed.
-- =====================================================================
local version = "1.0.0"

local M = {}

-- embedUrl -> host, hash (fragment part). nil + reason on failure.
function M.parseEmbedUrl(embedUrl)
    if type(embedUrl) ~= "string" or embedUrl == "" then
        return nil, nil, "empty embed URL"
    end
    local host = (embedUrl:match("^https?://([^/?#]+)") or ""):lower()
    host = host:gsub(":%d+$", "")
    local hash = embedUrl:match("#([^/?#]+)")
    if not host or host == "" then return nil, nil, "no host" end
    if not hash or hash == "" then return nil, nil, "no hash fragment" end
    return host, hash
end

function M.apiUrl(host, hash)
    return "https://" .. host .. "/api/public/resolve?file1=" .. url_encode(hash)
        .. "&host=" .. url_encode(host)
end

function M.requestHeaders(host)
    return {
        ["X-Forwarded-Host"] = host,
        ["Referer"]          = "https://" .. host .. "/",
        ["Accept"]           = "application/json, text/plain, */*",
    }
end

-- JSON body -> resolved url or nil + reason.
function M.resolveJson(body)
    if type(body) ~= "string" or body == "" then return nil, "empty response" end
    local ok, data = pcall(json_parse, body)
    if not ok or type(data) ~= "table" then return nil, "invalid JSON" end
    if (data.ok == true or data.ok == "true")
        and type(data.url) == "string" and data.url ~= "" then
        return data.url
    end
    local err = type(data.error) == "string" and data.error or "ok=false"
    return nil, err
end

-- Auto contract for autoresolve: public RPM player embeds
-- (https://<host>/#<hash>) — resolve API GET first, JSON parse.
-- Hosts seen on Kuramanime (2026-12-31): kurama.rpmvip.com and
-- kurama.p2pstream.online. Other *.rpmvip.com hosts stay with rpmvip.
-- UNVERIFIED stream: the API answers 404 {"ok":false,"error":"not found"}
-- live; resolveJson returns nil and the entry goes unresolved (embed
-- fallback on the plugin side).
M.autoHosts = { "kurama.rpmvip.com", "kurama.p2pstream.online" }

M.auto = {
    plan = function(entry, opts)
        local host, hash = M.parseEmbedUrl(entry.url)
        if not host or not hash then return nil end
        return {
            url = M.apiUrl(host, hash),
            headers = M.requestHeaders(host),
        }
    end,
    finish = function(body, entry, opts)
        local url, err = M.resolveJson(body)
        if not url then
            if type(log_error) == "function" then
                log_error("rpmpub: " .. tostring(err) .. " — " .. tostring(entry.url))
            end
            return {}
        end
        local host = (entry.url:match("^https?://([^/?#]+)") or ""):lower():gsub(":%d+$", "")
        local low = url:lower()
        return { {
            url = url,
            mime = low:find(".m3u8", 1, true) and "hls" or "mp4",
            headers = { ["Referer"] = "https://" .. host .. "/" },
        } }
    end,
}

return M
