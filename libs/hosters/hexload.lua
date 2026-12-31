-- =====================================================================
-- Lib: Hexload (XFileSharing-style /embed-<code> page).
-- Loaded via require_lib("hexload"). No dependencies on other libs.
--
-- The page has no stream in its HTML: the player POSTs to /download
-- (op=download3, method_free=1) and gets {"msg":"OK","result":{"url":…}}.
-- Live-verified 2026-12-07 (code 388kp03zk6ah): HTTP 200 + a direct mp4,
-- Range 206.
-- =====================================================================
local version = "1.0.0"

local M = {}

local TIMEOUT = 15000

-- Returns url, "mp4", origin — or nil.
function M.extract(embedUrl)
    local code = embedUrl:match("/embed%-(%w+)") or embedUrl:match("/(%w+)/?$")
    if not code then return nil end
    local origin = embedUrl:match("^(https?://[^/]+)")
    if not origin then return nil end

    local body = "op=download3&id=" .. code .. "&ajax=1&method_free=1&dataType=json"
    local r = http_post(origin .. "/download", body, {
        timeout = TIMEOUT,
        headers = {
            ["Referer"]          = embedUrl,
            ["Origin"]           = origin,
            ["X-Requested-With"] = "XMLHttpRequest",
        },
    })
    if not r.success then return nil end
    local data = json_parse(r.body)
    if type(data) ~= "table" or type(data.result) ~= "table" then return nil end
    local url = data.result.url
    if type(url) ~= "string" or url == "" then return nil end
    return url, "mp4", origin .. "/"
end

M.autoHosts = { "hexload" }

M.auto = {
    finish = function(body, entry, opts)
        local url, mime, ref = M.extract(entry.url)
        if type(url) ~= "string" or url == "" then return {} end
        local src = { url = url, mime = mime or "mp4" }
        if type(ref) == "string" and ref ~= "" then
            src.headers = { ["Referer"] = ref }
        end
        return { src }
    end,
}

return M
