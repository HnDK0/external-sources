-- =====================================================================
-- Lib: blogger — yoreplayer data -> blogger video.g -> batchexecute ->
--      videoplayback mp4 URLs (with itag quality labels).
-- Pure decode helpers + two-step HTTP contract: plugin does GET page and
-- POST batchexecute (timeouts/headers stay with caller).
-- Loaded via require_lib("blogger"); uses engine base64_decode, url_encode,
-- json_parse.
-- =====================================================================
local version = "1.0.0"

local M = {}

local ITAG_QUALITY = {
    ["7"]  = "240p",
    ["13"] = "144p",
    ["18"] = "360p",
    ["22"] = "720p",
    ["37"] = "1080p",
}

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function percentDecode(s)
    if type(s) ~= "string" then return s end
    return (s:gsub("%%(%x%x)", function(h)
        return string.char(tonumber(h, 16))
    end))
end

-- yoreplayer?data=<base64[%3D]> -> https://www.blogger.com/video.g?token=...
function M.videoUrlFromYoreplayer(embedUrl)
    if type(embedUrl) ~= "string" then return nil, "empty yoreplayer URL" end
    local data = embedUrl:match("[?&]data=([^&#]+)")
    if not data or data == "" then return nil, "no data param" end
    data = percentDecode(data)
    local decoded = base64_decode(data)
    if type(decoded) ~= "string" or decoded == "" then
        return nil, "data base64 decode failed"
    end
    decoded = trim(decoded)
    if not decoded:find("^https?://") then
        return nil, "data is not an absolute URL"
    end
    return decoded
end

function M.extractToken(url)
    if type(url) ~= "string" then return nil end
    local token = url:match("[?&]token=([^&#]+)")
    if token and token ~= "" then return token end
    return nil
end

function M.pageUrl(token)
    return "https://www.blogger.com/video.g?token=" .. tostring(token)
end

-- Page body -> sid, bl (both needed for batchexecute query).
function M.parsePage(body)
    if type(body) ~= "string" or body == "" then
        return nil, nil, "empty video.g page"
    end
    local sid = body:match('"FdrFJe":"([^"]+)"')
    local bl = body:match('"cfb2h":"([^"]+)"')
    if not sid or not bl then return nil, nil, "no FdrFJe/cfb2h in page" end
    return sid, bl
end

-- rpcids=WcwnYd and the /BloggerVideoPlayerUi/data/batchexecute path are
-- public Blogger player protocol constants (no secret key here).
function M.batchexecuteUrl(sid, bl, reqid)
    return "https://www.blogger.com/_/BloggerVideoPlayerUi/data/batchexecute"
        .. "?rpcids=WcwnYd&source-path=/video.g"
        .. "&f.sid=" .. url_encode(tostring(sid))
        .. "&bl=" .. url_encode(tostring(bl))
        .. "&hl=en-US&_reqid=" .. tostring(reqid or "12345") .. "&rt=c"
end

function M.requestBody(token)
    local fReq = '[[["WcwnYd","[\\"' .. tostring(token) .. '\\",null,0]",null,"generic"]]]'
    return "f.req=" .. url_encode(fReq)
end

function M.requestHeaders()
    return {
        ["Content-Type"]    = "application/x-www-form-urlencoded;charset=UTF-8",
        ["X-Same-Domain"]   = "1",
        ["X-Requested-With"] = "XMLHttpRequest",
        ["Referer"]         = "https://www.blogger.com/",
    }
end

local function qualityFor(url)
    local itag = url:match("[?&]itag=(%d+)")
    if itag and ITAG_QUALITY[itag] then return ITAG_QUALITY[itag] end
    if itag then return "itag " .. itag end
    return nil
end

local function addUrl(out, seen, url)
    if type(url) ~= "string" then return end
    url = trim(url):gsub("\\+$", "")
    if not url:find("^https?://") or not url:find("videoplayback", 1, true) then return end
    if not url:find("itag=", 1, true) then return end
    if seen[url] then return end
    seen[url] = true
    out[#out + 1] = url
end

local function collectUrls(value, out, seen, depth)
    depth = depth or 0
    if type(value) == "string" then
        addUrl(out, seen, value)
        -- Некоторые поля (streamingData) приходят JSON-строкой внутри JSON.
        if depth < 2 and #value > 2 then
            local first = value:sub(1, 1)
            if first == "{" or first == "[" then
                local ok, parsed = pcall(json_parse, value)
                if ok and type(parsed) == "table" then
                    collectUrls(parsed, out, seen, depth + 1)
                end
            end
        end
    elseif type(value) == "table" then
        local n = #value
        if n > 0 then
            for i = 1, n do collectUrls(value[i], out, seen, depth) end
        end
        for k, v in pairs(value) do
            if not (type(k) == "number" and k >= 1 and k <= n and k % 1 == 0) then
                collectUrls(v, out, seen, depth)
            end
        end
    end
end

-- batchexecute response -> list { url, label, mime="mp4" } or nil + reason.
function M.parseResponse(body)
    if type(body) ~= "string" or body == "" then
        return nil, "empty batchexecute response"
    end
    local urls, seen = {}, {}
    for line in body:gmatch("[^\r\n]+") do
        if line:find('"wrb.fr"', 1, true) and line:find('"WcwnYd"', 1, true) then
            local ok, outer = pcall(json_parse, line)
            if ok and type(outer) == "table" then
                for _, row in ipairs(outer) do
                    if type(row) == "table" and row[1] == "wrb.fr"
                        and type(row[3]) == "string" then
                        local ok2, inner = pcall(json_parse, row[3])
                        if ok2 and type(inner) == "table" then
                            collectUrls(inner, urls, seen)
                        end
                    end
                end
            end
        end
    end
    if #urls == 0 then
        -- Fallback for unparseable body: double/once escaped \u003d \u0026 \u002f.
        local flat = body
        flat = flat:gsub("\\\\u003d", "="):gsub("\\\\u0026", "&"):gsub("\\\\u002f", "/")
        flat = flat:gsub("\\u003d", "="):gsub("\\u0026", "&"):gsub("\\u002f", "/")
        for raw in flat:gmatch('https?://[^"\'%s<>]+') do
            addUrl(urls, seen, raw)
        end
    end
    if #urls == 0 then return nil, "no videoplayback URL with itag in response" end
    local out = {}
    for _, url in ipairs(urls) do
        out[#out + 1] = { url = url, label = qualityFor(url), mime = "mp4" }
    end
    return out
end

local function bloggerTarget(url)
    local low = (url or ""):lower()
    if not low:find("yoreplayer", 1, true) then return url end
    local target = M.videoUrlFromYoreplayer(url)
    return type(target) == "string" and target or nil
end

M.autoHosts = { "blogger.com/video.g", "yoreplayer" }

M.auto = {
    match = function(url, host)
        local low = (url or ""):lower()
        return low:find("blogger.com/video.g", 1, true) ~= nil
            or low:find("yoreplayer", 1, true) ~= nil
    end,
    plan = function(entry, opts)
        local target = bloggerTarget(entry.url)
        if not target then return nil end
        local token = M.extractToken(target)
        if not token then return nil end
        return { url = M.pageUrl(token) }
    end,
    finish = function(body, entry, opts)
        local target = bloggerTarget(entry.url)
        local token = target and M.extractToken(target)
        if not token then return {} end
        local sid, bl = M.parsePage(body)
        if not sid or not bl then return {} end
        local rpcUrl = M.batchexecuteUrl(sid, bl, "12345")
        local okPost, pr = pcall(http_post, rpcUrl, M.requestBody(token), {
            headers = M.requestHeaders(),
        })
        if not okPost or type(pr) ~= "table" or not pr.success then return {} end
        local list = M.parseResponse(pr.body)
        if type(list) ~= "table" then return {} end
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = {
                    url = s.url,
                    mime = s.mime or "mp4",
                    name = s.label,
                    headers = { ["Referer"] = "https://www.blogger.com/" },
                }
            end
        end
        return out
    end,
}

return M
