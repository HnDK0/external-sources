-- =====================================================================
-- Lib: MEGA public-file link normaliser for video plugins.
--      The engine plays AES-128-CTR natively (native MegaDataSource);
--      a plugin only needs to hand over mega://<handle>#<key>.
-- =====================================================================
local version = "1.0.0"

local M = {}

-- Public links: /file/, /embed/ and the legacy #!handle!key form. A folder
-- link has no key, so it stays unresolved (nil).
function M.streamUrl(link)
    if type(link) ~= "string" then return nil end
    -- mega.nz and the legacy mega.co.nz mirror; the app accepts both.
    local normalized = link:gsub("mega%.co%.nz", "mega.nz")
    local handle, key = normalized:match("mega%.nz/embed/([%w_-]+)#([%w_-]+)")
    if not handle then handle, key = normalized:match("mega%.nz/file/([%w_-]+)#([%w_-]+)") end
    if not handle then handle, key = normalized:match("mega%.nz/#!([%w_-]+)!([%w_-]+)") end
    if not handle or #handle ~= 8 or #key < 40 then return nil end
    return "mega://" .. handle .. "#" .. key
end

M.autoHosts = { "mega.nz", "mega.co.nz" }

M.auto = {
    finish = function(body, entry, opts)
        -- Kuramanime embeds use mega.nz/embed/<handle>!<key> (no '#'); the
        -- helper only understands the '#' form — normalize before calling it.
        local url = type(entry.url) == "string" and entry.url or ""
        url = url:gsub("mega%.co%.nz", "mega.nz")
        local handle, key = url:match("mega%.nz/embed/([%w_-]+)!([%w_-]+)")
        if handle then url = "https://mega.nz/embed/" .. handle .. "#" .. key end
        local stream = M.streamUrl(url)
        if type(stream) ~= "string" or stream == "" then return {} end
        return { { url = stream, name = "MEGA" } }
    end,
}

return M
