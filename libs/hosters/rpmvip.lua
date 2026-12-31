-- =====================================================================
-- Lib: rpmvip — RPM v5 embed (https://s1.rpmvip.com/#<hash>) resolves via
--      GET /api/public/resolve?file1=<hash>&host=<host> with
--      X-Forwarded-Host + Referer headers; JSON { ok, url }.
--      The API path comes from the live RPM v5 player HTML (public
--      protocol constant; no crypto key here). Plugin does HTTP; lib
--      builds URL/headers and parses JSON.
-- Loaded via require_lib("rpmvip"); uses engine url_encode, json_parse.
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
        ["Referer"]         = "https://" .. host .. "/",
        ["Accept"]          = "application/json, text/plain, */*",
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

-- Auto contract for autoresolve: resolve API GET first, JSON parse.
-- kurama.rpmvip.com is the public RPM player handled by rpmpub.
M.autoHosts = { "rpmvip", "embedseek" }

M.auto = {
    match = function(url, host)
        local low = (url or ""):lower()
        if low:find("kurama.rpmvip.com", 1, true) then return false end
        return low:find("rpmvip", 1, true) ~= nil
            or low:find("embedseek", 1, true) ~= nil
    end,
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
                log_error("rpmvip: " .. tostring(err) .. " — " .. tostring(entry.url))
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
