-- =====================================================================
-- Lib: D.Tube resolver — the player is a SPA, but the JSON cover
--      https://api.d.tube/videos/<id> is open -> video_url (master.m3u8).
-- Merged from two copies: id/anichin.lua:536-543 and id/animexin.lua:
-- 510-517 (the parse was identical; animexin also typed the stream as
-- hls, which is kept — the URL always ends in master.m3u8).
-- Loaded via require_lib("dtube"). No dependencies on other libs.
--
-- Pure decode: the caller does the batch GET (Referer
-- https://play.d.tube/); logging stays with the caller.
-- =====================================================================
local version = "1.0.0"

local M = {}

-- body — the JSON cover of the video.
-- Returns a list of { url, mime = "hls" } (possibly empty).
function M.resolve(body)
    if type(body) ~= "string" then return {} end
    local ok, data = pcall(json_parse, body)
    if not ok or type(data) ~= "table" then return {} end
    local url = data.video_url
    if type(url) ~= "string" or url == "" then return {} end
    return { { url = url, mime = "hls" } }
end

local function apiUrl(url)
    local low = (url or ""):lower()
    if low:find("api.d.tube/videos/", 1, true) then return url end
    local id = (url or ""):match("[?&]v=([^&#]+)")
    if not id or id == "" then return nil end
    return "https://api.d.tube/videos/" .. id
end

M.autoHosts = { "d.tube" }

M.auto = {
    match = function(url, host)
        local low = (url or ""):lower()
        return low:find("d.tube", 1, true) ~= nil
    end,
    plan = function(entry, opts)
        local url = apiUrl(entry.url)
        if not url then return nil end
        return {
            url = url,
            headers = { ["Referer"] = "https://play.d.tube/" },
        }
    end,
    finish = function(body, entry, opts)
        local list = M.resolve(body)
        if type(list) ~= "table" then return {} end
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime or "hls" }
            end
        end
        return out
    end,
}

return M
