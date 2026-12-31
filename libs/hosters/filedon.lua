-- =====================================================================
-- Lib: filedon — filedon.co/embed/<slug> HTML -> #app data-page JSON ->
--      props.url (signed R2 mp4) / props.media.hls_url (HLS).
-- Loaded via require_lib("filedon"); uses engine json_parse.
-- =====================================================================
local version = "1.0.0"

local M = {}

local function unescapeHtml(s)
    s = s:gsub("&quot;", '"'):gsub("&#34;", '"')
        :gsub("&#39;", "'"):gsub("&#039;", "'")
        :gsub("&lt;", "<"):gsub("&gt;", ">")
        :gsub("&amp;", "&")
    return s
end

function M.parseJson(body)
    if type(body) ~= "string" or body == "" then return nil, "empty body" end
    local raw = body:match('data%-page="([^"]*)"') or body:match("data%-page='([^']*)'")
    if not raw or raw == "" then return nil, "no data-page attribute" end
    raw = unescapeHtml(raw)
    local ok, data = pcall(json_parse, raw)
    if not ok or type(data) ~= "table" then return nil, "data-page is not valid JSON" end
    return data
end

-- body -> list { url, mime, label? } or nil + reason.
function M.resolve(body)
    local data, err = M.parseJson(body)
    if not data then return nil, err end
    local props = type(data.props) == "table" and data.props or {}
    local out, seen = {}, {}
    if type(props.url) == "string" and props.url ~= "" then
        seen[props.url] = true
        out[#out + 1] = { url = props.url, mime = "mp4" }
    end
    local media = type(props.media) == "table" and props.media or nil
    if media and type(media.hls_url) == "string" and media.hls_url ~= ""
        and not seen[media.hls_url] then
        seen[media.hls_url] = true
        out[#out + 1] = { url = media.hls_url, mime = "hls", label = "hls" }
    end
    if #out == 0 then return nil, "no props.url / props.media.hls_url" end
    return out
end

M.autoHosts = { "filedon" }

M.auto = {
    plan = function(entry, opts)
        return { url = entry.url }
    end,
    finish = function(body, entry, opts)
        local list = M.resolve(body)
        if type(list) ~= "table" then return {} end
        local out = {}
        for _, s in ipairs(list) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = s.mime, name = s.label }
            end
        end
        return out
    end,
}

return M
