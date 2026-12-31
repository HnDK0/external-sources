-- =====================================================================
-- Lib: mixdrop (MDCore.wurl)
-- Loaded via require_lib("mixdrop"); uses require_lib("urls").
-- =====================================================================
local version = "1.1.0"

local urls = require_lib("urls")

local M = {}

function M.extractMixdrop(both, embedUrl)
    local u = both:match('MDCore%.wurl%s*=%s*"([^"]+)"')
    if u then return urls.resolve(u, embedUrl), "mp4", urls.origin(embedUrl) end
    return nil
end

M.autoHosts = { "mixdrop", "mxdrop" }

M.auto = {
    match = function(url, host)
        local h = (host or ""):lower()
        return h:find("mixdrop", 1, true) ~= nil or h:find("mxdrop", 1, true) ~= nil
    end,
    plan = function(entry, opts)
        return { url = entry.url }
    end,
    finish = function(body, entry, opts)
        local both = body
        if type(urls) == "table" and type(urls.unescapeSlashes) == "function" then
            both = urls.unescapeSlashes(body)
        end
        local url, mime, origin = M.extractMixdrop(both, entry.url)
        if type(url) ~= "string" or url == "" then return {} end
        local src = { url = url, mime = mime or "mp4" }
        if type(origin) == "string" and origin ~= "" then
            src.headers = { ["Referer"] = origin }
        end
        return { src }
    end,
}

return M
