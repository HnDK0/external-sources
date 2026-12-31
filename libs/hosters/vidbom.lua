-- =====================================================================
-- Lib: vidbom family (vidbom / vadbom / vedbam / myvid / segavid /
--      vidshare / vidsharer) — embed -> sources:[{file, label}].
-- Merged from two copies: ar/anime4up.lua:578-621 (VIDBOM_PATTERNS,
-- isVidbomLink, resolveVidbom) and ar/witanime.lua:1250-1274
-- (resolveVidbom + its own single-pattern host check).
-- Loaded via require_lib("vidbom"). No dependencies on other libs.
--
-- The body parsing is identical in both copies; the host check is the
-- union: ar/witanime matched only "//v[aie]d[bp][aoe]?m" (the literal
-- reference regex), ar/anime4up the four patterns covering the whole
-- family — the union routes every family domain to this parser.
-- HTTP stays with the caller (only ar/witanime fetches the embed).
-- =====================================================================
local version = "1.0.0"

local M = {}

-- VIDBOM_REGEX of Anime4Up.kt: alternation (|) does not exist in Lua
-- patterns, so instead of one regex there is a list; as in the reference
-- there is no "//" anchor — the host name matches anywhere in the URL
-- (subdomains included), but only after a dot.
local PATTERNS = {
    "v[aie]d[bp][aoe]?m%.",      -- vidbom / vadbom / vedbam
    "myvii?d%.",                 -- myvid / myviid
    "segavid%.",                 -- segavid
    "v[aei][aei]?dshar[er]?%.",  -- vidshare / vidsharer
}

function M.isLink(link)
    if type(link) ~= "string" then return false end
    local low = link:lower()
    for _, p in ipairs(PATTERNS) do
        if low:find(p) then return true end
    end
    return false
end

-- Embed body -> list of { url, quality }, possibly empty.
-- The reference reads script:containsData(sources) and cuts the body by
-- substringAfter("sources: [") + substringBefore("],").
function M.parseSources(body)
    if type(body) ~= "string" then return {} end
    local p = body:find("sources: [", 1, true)
    local rest = p and body:sub(p + 10) or nil
    local data = rest and (rest:match("^(.-)%],") or rest) or nil
    if not data then return {} end
    local out = {}
    for src, label in data:gmatch('file:"([^"]+)".-label:"([^"]*)"') do
        -- Reference: "Vidbom: " + label, longer than 15 chars -> "Vidshare: 480p".
        local quality = "Vidbom: " .. label
        if #quality > 15 then quality = "Vidshare: 480p" end
        out[#out + 1] = { url = src, quality = quality }
    end
    return out
end

-- Auto contract for autoresolve: host match comes from isLink/PATTERNS;
-- embed GET, sources parse in parseSources(). UNVERIFIED live.
-- Hints cover PATTERNS: v{a,i,e}d{b,p}[aoe]?m. -> v?db/v?dp prefixes,
-- myvii?d. -> myvid/myviid, segavid., v[aei][aei]?dshar[er]?.
M.autoHosts = {
    "vadb", "vidb", "vedb", "vadp", "vidp", "vedp",
    "myvid", "myviid", "segavid", "dshar",
}

local function autoMimeOf(u)
    local path = ((u or ""):match("^[^?#]+") or ""):lower()
    if path:find("%.m3u8$") then return "hls" end
    if path:find("%.mp4$") then return "mp4" end
    return nil
end

M.auto = {
    match = function(url, host)
        local yes, res = pcall(M.isLink, url)
        return yes and res == true
    end,
    plan = function(entry, opts)
        local headers = nil
        if type(opts) == "table" and type(opts.referer) == "string" and opts.referer ~= "" then
            headers = { ["Referer"] = opts.referer }
        end
        return { url = entry.url, headers = headers }
    end,
    finish = function(body, entry, opts)
        local referer = (type(opts) == "table" and type(opts.referer) == "string"
            and opts.referer ~= "") and opts.referer or entry.url
        local headers = { ["Referer"] = referer }
        local out = {}
        for _, s in ipairs(M.parseSources(body) or {}) do
            if type(s) == "table" and type(s.url) == "string" and s.url ~= "" then
                out[#out + 1] = { url = s.url, mime = autoMimeOf(s.url), name = s.quality, headers = headers }
            end
        end
        return out
    end,
}

return M
