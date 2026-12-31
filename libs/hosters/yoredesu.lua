-- =====================================================================
-- Lib: yoredesu — yoredesu.blogspot.com/?type=multi|single&link=<b64>.
-- The page renders links client-side from the `link` query param, so no
-- HTTP is needed: percent-decode + base64_decode -> single URL or JSON
-- array [{ html, url, default }].
-- Loaded via require_lib("yoredesu"); uses engine base64_decode, json_parse.
-- =====================================================================
local version = "1.0.0"

local M = {}

local function percentDecode(s)
    if type(s) ~= "string" then return s end
    return (s:gsub("%%(%x%x)", function(h)
        return string.char(tonumber(h, 16))
    end))
end

-- embedUrl -> list { url, label? } or nil + reason.
function M.resolve(embedUrl)
    if type(embedUrl) ~= "string" then return nil, "empty yoredesu URL" end
    local link = embedUrl:match("[?&]link=([^&#]+)")
    if not link or link == "" then return nil, "no link param" end
    local decoded = base64_decode(percentDecode(link))
    if type(decoded) ~= "string" or decoded == "" then
        return nil, "link base64 decode failed"
    end
    decoded = decoded:gsub("^%s+", ""):gsub("%s+$", "")
    local type_ = embedUrl:match("[?&]type=([^&#]+)") or ""

    if type_ == "multi" or decoded:sub(1, 1) == "[" then
        local ok, arr = pcall(json_parse, decoded)
        if not ok or type(arr) ~= "table" then
            return nil, "multi link is not valid JSON"
        end
        local out = {}
        for _, item in ipairs(arr) do
            if type(item) == "table" and type(item.url) == "string" and item.url ~= "" then
                local label = type(item.html) == "string" and item.html or nil
                out[#out + 1] = { url = item.url, label = label }
            elseif type(item) == "string" and item:find("^https?://") then
                out[#out + 1] = { url = item }
            end
        end
        if #out == 0 then return nil, "no URLs in multi link JSON" end
        return out
    end

    if decoded:find("^https?://") then
        return { { url = decoded } }
    end
    return nil, "decoded link is not URL or JSON"
end

-- Auto contract for autoresolve: pure decode (no HTTP).
-- Matches yoredesu.blogspot.com and blogspot.com?link=... (not gdrive).
-- UNVERIFIED live via autoresolve.
local function autoMimeOf(u)
    local path = ((u or ""):match("^[^?#]+") or ""):lower()
    if path:find("%.m3u8$") then return "hls" end
    if path:find("%.mp4$") then return "mp4" end
    return nil
end

M.autoHosts = { "yoredesu", "blogspot.com" }

M.auto = {
    match = function(url, host)
        local low = (url or ""):lower()
        local h = (host or ""):lower()
        if low:find("yoredesu", 1, true) then return true end
        if h == "blogspot.com" or h:sub(-13) == ".blogspot.com" then
            if low:find("[?&]link=") and not low:find("[?&]provider=gdrive") then
                return true
            end
        end
        return false
    end,
    finish = function(body, entry, opts)
        local list = M.resolve(entry.url)
        if type(list) ~= "table" then return {} end
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = autoMimeOf(s.url), name = s.label }
            end
        end
        return out
    end,
}

return M
