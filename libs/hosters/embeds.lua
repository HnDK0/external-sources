-- =====================================================================
-- Lib: dispatcher por servidor (extractFromEmbed).
-- Se carga via require_lib("embeds"); internamente carga las libs de
-- cada embebedor (dood, mixdrop, mp4upload, voe, savefiles, bysekoze,
-- hgcloud/streamwish, hexload) + urls/hls y usa el API del motor
-- unpack_packed (devuelve "" cuando no hay empaquetador). Los hosts con
-- gate JS (stub "Page is loading") se reintentan con el WebView oculto.
-- =====================================================================
local version = "1.3.2"

local urls      = require_lib("urls")
local hls       = require_lib("hls")
local dood      = require_lib("dood")
local mixdrop   = require_lib("mixdrop")
local mp4upload = require_lib("mp4upload")
local voe       = require_lib("voe")
local savefiles = require_lib("savefiles")
local bysekoze  = require_lib("bysekoze")
local hgcloud   = require_lib("hgcloud")
local hexload   = require_lib("hexload")

local M = {}

function M.extractFromEmbed(emb, body)
    local host = urls.hostOf(emb.url)
    local name = (emb.name or ""):lower()

    -- engine contract: unpack_packed returns "" when there is no packer;
    -- nil must never reach the concatenation below (it would be a concat
    -- crash instead of a graceful skip).
    local packed = ""
    if body:find("p,a,c,k,e,d", 1, true) then
        local un = unpack_packed(body)
        if type(un) == "string" and un ~= "" then packed = un end
    end
    local both = urls.unescapeSlashes(packed ~= "" and (packed .. "\n" .. body) or body)

    -- JS loader hosts (hglink/streamwish): a 452-byte "Page is loading" stub
    -- whose main.js redirects to the real player. Only the hidden WebView can
    -- run it; the returned document carries the packed player config.
    -- hgcloud hosts are excluded here: their config is reachable over plain
    -- HTTP from the known mirrors (branch below), no WebView needed.
    local hgHost = host:find("hglink") or host:find("streamwish") or host:find("vibuxer")
        or host:find("hanerix") or host:find("audinifer") or host:find("playnixes")
    local gateRef
    if not hgHost and body:find("Page is loading", 1, true) and type(webview_fetch) == "function" then
        local html = webview_fetch(emb.url, { expect = "jwplayer" })
        if type(html) == "string" and html ~= "" then
            body = html
            gateRef = html:match('src="(https://[^/"]+)/player/')
                or html:match('(https://[^/"]+)/js/jquery%.min%.js')
            packed = ""
            if body:find("p,a,c,k,e,d", 1, true) then
                local un = unpack_packed(body)
                if type(un) == "string" and un ~= "" then packed = un end
            end
            both = urls.unescapeSlashes(packed ~= "" and (packed .. "\n" .. body) or body)
        end
    end

    if host:find("dood") or host:find("dsvplay") or name:find("dsv") or name:find("dood")
        or body:find("/pass_md5/", 1, true) then
        local u, mime, ref = dood.resolveDood(emb.url, body)
        if u then return u, mime, ref end
    end

    if host:find("mp4upload") or name:find("mp4upload") then
        local u, mime, ref = mp4upload.extractMp4upload(both)
        if u then return u, mime, ref end
    end

    if host:find("mixdrop") or host:find("mxdrop") or both:find("MDCore.wurl", 1, true) then
        local u, mime, ref = mixdrop.extractMixdrop(both, emb.url)
        if u then return u, mime, ref end
    end

    if host:find("voe") or name == "voe" then
        local u, mime, ref = voe.extractVoe(emb.url, body)
        if u then return u, mime, ref end
    end

    if host:find("savefiles") or name:find("savefiles") then
        local u, mime, ref = savefiles.extractSavefiles(emb.url)
        if u then return u, mime, ref end
    end

    if host:find("byse") or name:find("byse") then
        local u, mime, ref = bysekoze.extractBysekoze(emb.url)
        if u then return u, mime, ref end
    end

    if host:find("hexload") then
        local u, mime, ref = hexload.extract(emb.url)
        if u then return u, mime, ref end
    end

    -- StreamWish / hgcloud rotator family: the /e/<id> page is a "Page is
    -- loading" stub; the packed config lives on a mirror (vibuxer & co).
    if hgHost or (body:find("Page is loading", 1, true) and body:find("/main.js", 1, true)) then
        local urls, finalRef = hgcloud.resolve(body, emb.url, function(u, ref)
            local r = http_get(u, { timeout = 15000, headers = { ["Referer"] = ref } })
            if not r.success then return "", r.code end
            return r.body, r.code
        end)
        if #urls > 0 then
            -- Prefer a candidate this network can actually reach: hgcloud
            -- returns master.txt (hls3) before master.m3u8 (hls2), and either
            -- edge can be blocked while the other serves.
            for _, u in ipairs(urls) do
                local r = http_get(u, { timeout = 8000, headers = { ["Referer"] = finalRef } })
                if r.success then return u, "hls", finalRef end
            end
            return urls[1], "hls", finalRef
        end
    end

    local u, mime = hls.pickStream(both, emb.url)
    if u then return u, mime, gateRef or urls.origin(emb.url) end
    return nil
end

return M
