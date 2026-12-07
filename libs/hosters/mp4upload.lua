-- =====================================================================
-- Lib: mp4upload
-- Loaded via require_lib("mp4upload"). No dependencies on other libs.
--
-- The legacy embed has player.src("…"); the current page (2026-12-07) is a
-- <video-player> web component that loads its source from player.js, so the
-- only false-positive-free rule left is: the URL path must END in .mp4.
-- Without it "www.mp4upload.com/.../m4.css" matched ".mp4" inside the HOST
-- and the dispatcher handed the player a stylesheet.
-- =====================================================================
local M = {}

local function isMp4(u)
    local path = (u:match("^[^?]+") or u):lower()
    return path:find("%.mp4$") ~= nil
end

function M.extractMp4upload(both)
    local u = both:match('player%.src%(%s*"([^"]+)"')
        or both:match('player%.src%(%s*{.-src%s*:%s*"([^"]+)"')
    if u and isMp4(u) then return u, "mp4", "https://www.mp4upload.com/" end
    for cand in both:gmatch('src%s*:%s*"(https?://[^"]+)"') do
        if isMp4(cand) then return cand, "mp4", "https://www.mp4upload.com/" end
    end
    return nil
end

return M
