-- =====================================================================
-- Lib: abyssplayer — player.abyssplayer.com/<slug> page `const datas`
--      (base64) -> JSON { slug, md5_id, user_id, media(byte string) }.
--      Decrypt media: AES-256-CTR, key = hex(md5("user_id:slug:md5_id"))
--      (32 ASCII bytes), IV = first 16 ASCII chars of that hex.
--      Decrypted JSON has mp4.sources/fristDatas; SW streams chunks, so a
--      single playable URL exists only if sources[].file/url (or hls URL)
--      is present. Otherwise resolve() returns nil + reason (plugin logs
--      skip; no embed fallback — player top-redirects to abyss.to).
-- Loaded via require_lib("abyssplayer"); uses engine base64_decode_bytes,
-- md5, aes_ctr, json_parse.
-- =====================================================================
local version = "1.0.0"

local M = {}

local function toHex(s)
    return (s:gsub(".", function(c)
        return string.format("%02x", string.byte(c))
    end))
end

local JSON_ESCAPES = {
    ['"'] = '"', ["\\"] = "\\", ["/"] = "/",
    b = "\b", f = "\f", n = "\n", r = "\r", t = "\t",
}

-- Extract raw bytes of JSON string field `"media":"..."` (JSON escapes
-- decoded byte-wise; high bytes stay single bytes).
local function extractMediaBytes(raw)
    local start = string.find(raw, '"media":"', 1, true)
    if not start then return nil end
    local i = start + #'"media":"'
    local out = {}
    while i <= #raw do
        local c = raw:sub(i, i)
        if c == "\\" then
            local n = raw:sub(i + 1, i + 1)
            if n == "u" then
                local hx = raw:sub(i + 2, i + 5)
                local v = tonumber(hx, 16)
                if v then
                    if v <= 255 then
                        out[#out + 1] = string.char(v)
                    else
                        out[#out + 1] = "?"
                    end
                end
                i = i + 6
            else
                out[#out + 1] = JSON_ESCAPES[n] or n
                i = i + 2
            end
        elseif c == '"' then
            break
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return table.concat(out)
end

local function addSource(out, seen, url, label, mime)
    if type(url) ~= "string" or url == "" then return end
    url = url:gsub("\\/", "/"):gsub("\\u0026", "&"):gsub("&amp;", "&")
    if not url:find("^https?://") then return end
    if seen[url] then return end
    seen[url] = true
    local entry = { url = url, label = label, mime = mime }
    local low = url:lower()
    if low:find("%.m3u8") then entry.mime = "hls" end
    out[#out + 1] = entry
end

local function collectNode(node, out, seen, label, defaultMime)
    if type(node) == "string" then
        if node:find("^https?://") then addSource(out, seen, node, label, defaultMime) end
        return
    end
    if type(node) ~= "table" then return end
    if type(node.file) == "string" then
        addSource(out, seen, node.file, type(node.label) == "string" and node.label or label, defaultMime)
    end
    if type(node.url) == "string" then
        addSource(out, seen, node.url, type(node.label) == "string" and node.label or label, defaultMime)
    end
    if type(node.sources) == "table" then
        for _, child in ipairs(node.sources) do
            collectNode(child, out, seen, label, defaultMime)
        end
    end
end

-- Page HTML -> list { url, label?, mime? } or nil + reason.
function M.resolve(body)
    if type(body) ~= "string" or body == "" then return nil, "empty page" end
    local datas = body:match('datas%s*=%s*"([^"]+)"')
    if not datas then return nil, "no datas blob in page" end
    local raw = base64_decode_bytes(datas)
    if type(raw) ~= "string" or raw == "" then return nil, "datas base64 decode failed" end

    local slug  = raw:match('"slug"%s*:%s*"([^"]+)"')
    local md5id = raw:match('"md5_id"%s*:%s*(%d+)')
    local uid   = raw:match('"user_id"%s*:%s*(%d+)')
    if not slug or not md5id or not uid then
        return nil, "slug/md5_id/user_id not found in datas"
    end
    local media = extractMediaBytes(raw)
    if not media or media == "" then return nil, "media blob not found in datas" end

    local key = toHex(md5(uid .. ":" .. slug .. ":" .. md5id))
    local ok, plain = pcall(aes_ctr, media, key, key:sub(1, 16))
    if not ok or type(plain) ~= "string" or plain == "" then
        return nil, "media AES-CTR decrypt failed"
    end
    local ok2, data = pcall(json_parse, plain)
    if not ok2 or type(data) ~= "table" then
        return nil, "decrypted media is not JSON"
    end

    local out, seen = {}, {}
    if type(data.mp4) == "table" or type(data.mp4) == "string" then
        collectNode(data.mp4, out, seen, "mp4", "mp4")
    end
    if type(data.hls) == "table" or type(data.hls) == "string" then
        collectNode(data.hls, out, seen, "hls", "hls")
    end
    if #out == 0 then
        return nil, "no single stream URL (SW chunks only: fristDatas)"
    end
    return out
end

return M
