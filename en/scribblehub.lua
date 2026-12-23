-- ── Metadata ──────────────────────────────────────────────────────────────────
-- ScribbleHub: web novels and fanfics in English. Ranking, search and Series
-- Finder with filters (genres, tags, numeric ranges); search text combines
-- with the selected filters through the reserved "_query" field.
-- Book details are fetched directly without a plugin-side page cache, so
-- library refresh always sees fresh status, date and rating.
id           = "scribblehub"
name         = "ScribbleHub"
version      = "1.0.8"
baseUrl      = "https://www.scribblehub.com/"
language     = "en"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/scribblehub.png"

-- The app passes the search text inside getCatalogFiltered (reserved key
-- "_query") so it can be combined with the selected filters. Must be boolean.
search_filters = true

-- ── Helpers ───────────────────────────────────────────────────────────────────

-- Old builds ship no require_lib: keep the plugin loadable (a top-level error
-- would drop it from the source list) and fail with a visible message on the
-- first call instead. Shared libs load lazily and are cached per session.
local _libs
local function LIB(id)
  if type(require_lib) ~= "function" then
    show_error("Requires NoveLA update", "This plugin needs the shared libraries")
    error("Requires NoveLA update (require_lib)", 0)
  end
  if not _libs then _libs = {} end
  if not _libs[id] then _libs[id] = require_lib(id) end
  return _libs[id]
end

local function absUrl(href)
  return LIB("urls").absUrl(baseUrl, href)
end

-- Engine global url_encode delegates to the shared catalog lib.
local url_encode = function(s) return LIB("catalog").urlEncode(s) end

-- Standard chapter-text cleanup from the shared content lib; the local extra
-- also strips leading "Глава N" headers not covered by the English transform.
local function applyStandardContentTransforms(text)
  text = LIB("content").standardTransforms(text, { domain = baseUrl, lang = "en" })
  if text == "" then return "" end
  text = regex_replace(text, "(?i)\\A[\\s\\p{Z}\\uFEFF]*((Глава\\s+\\d+)[^\\n\\r]*[\\n\\r\\s]*)+", "")
  return string_trim(text)
end

-- Book page is fetched directly for each getter; the engine shares the
-- request across the getters of one book() and drops it afterwards.
local function fetchPage(url)
  local r = http_get(url)
  if r and r.success and r.body and r.body ~= "" then return r.body end
  log_error("scribblehub: failed to load " .. tostring(url) .. " (HTTP " .. tostring(r and r.code) .. ")")
  return nil
end

local monthNames = {
  Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6,
  Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12,
}

local function normalizeDate(raw)
  if not raw or raw == "" then return nil end
  local mon, d, y = string.match(raw, "(%a%a%a)%s+(%d+),%s+(%d%d%d%d)")
  if not mon then return nil end
  local m = monthNames[mon]
  if not m then return nil end
  return string.format("%04d-%02d-%02d", tonumber(y), m, tonumber(d))
end

-- Recent dates are shown relatively ("16 hours ago"); used as a second try
-- when the absolute "Mon D, YYYY" format does not match.
local function normalizeRelativeDate(raw)
  if not raw or raw == "" then return nil end
  local n, unit = string.match(raw, "(%d+)%s+(%a+)%s+ago")
  if not n then return nil end
  local mult = {
    min = 60, mins = 60, minute = 60, minutes = 60,
    hour = 3600, hours = 3600,
    day = 86400, days = 86400,
    week = 7 * 86400, weeks = 7 * 86400,
    month = 30 * 86400, months = 30 * 86400,
    year = 365 * 86400, years = 365 * 86400,
  }
  local secs = mult[unit]
  if not secs then return nil end
  return os.date("%Y-%m-%d", os.time() - tonumber(n) * secs)
end

-- The book page has several span.rnd_stats (Content Warning, Report Story,
-- and the real status line). html_select_first picks the wrong one, so walk
-- all matches and keep the one that actually contains "Updated".
local function findStatusLine(body)
  for _, el in ipairs(html_select(body, "span.rnd_stats + span")) do
    local txt = string_clean(el.text)
    if string.find(txt, "Updated", 1, true) then
      return txt
    end
  end
  return nil
end

-- ── Catalog ───────────────────────────────────────────────────────────────────

-- Each .search_main_box card carries the computed rating as plain text
-- "(4.6)" inside .search_ratings; no need to parse stars.
local function parseCatalogCards(body)
  local items = {}
  for _, card in ipairs(html_select(body, ".search_main_box")) do
    local titleEl = html_select_first(card.html, ".search_title a")
    if titleEl then
      local bookUrl = absUrl(titleEl.href)
      local cover   = html_attr(card.html, ".search_img img", "src")
      local t = string_clean(titleEl.text)
      if bookUrl ~= "" and t ~= "" then
        local item = { title = t, url = bookUrl, cover = absUrl(cover) }
        local ratingEl = html_select_first(card.html, ".search_ratings")
        if ratingEl then
          local rating = string.match(string_clean(ratingEl.text), "[%d%.]+")
          if rating then item.rating = rating end
        end
        table.insert(items, item)
      end
    end
  end
  return items
end

function getCatalogList(index)
  local page = LIB("catalog").nextIndex(index)
  local url = baseUrl .. "series-ranking/?sort=1&order=2&pg=" .. tostring(page)

  local r = http_get(url)
  if not r.success then return { items = {}, hasNext = false } end

  local items = parseCatalogCards(r.body)
  return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

-- ── Search ────────────────────────────────────────────────────────────────────
--
-- The default WordPress search ?s=<q>&post_type=fictionposts is broken on the
-- site (the "Search Results" page is empty even in a live browser). Working
-- search is series-finder with the sh=<query> parameter (checked live:
-- sh=god returns 25 relevant series per page, pagination through pg=).

function getCatalogSearch(index, query)
  local page = LIB("catalog").nextIndex(index)
  local url = baseUrl .. "series-finder/?sf=1&sh=" .. url_encode(query) ..
              "&sort=ratings&order=desc&pg=" .. tostring(page)

  local r = http_get(url)
  if not r.success then return { items = {}, hasNext = false } end

  local items = parseCatalogCards(r.body)
  return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end

-- ── Book details ──────────────────────────────────────────────────────────────

-- The book page contains several span.rnd_stats; the status/date pair lives
-- in the following span: "Ongoing - Updated <date>".

function getBookTitle(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return nil end
  local el = html_select_first(body, "div.fic_title")
  if el then return string_clean(el.text) end
  -- Fallback: og:title (WordPress provides it on almost every page).
  local og = html_attr(body, "meta[property='og:title']", "content")
  if og ~= "" then return string_clean(og) end
  log_error("scribblehub: book page has no title: " .. tostring(bookUrl))
  show_error("ScribbleHub", "The book page does not contain the expected title.")
  return nil
end

function getBookCoverImageUrl(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return nil end
  local src = html_attr(body, ".fic_image img", "src")
  if src == "" then src = html_attr(body, ".novel-cover img", "src") end
  if src == "" then src = html_attr(body, "meta[property='og:image']", "content") end
  if src ~= "" then return absUrl(src) end
  return nil
end

function getBookDescription(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return nil end
  local el = html_select_first(body, ".wi_fic_desc")
  if el then return string_trim(el.text) end
  local og = html_attr(body, "meta[property='og:description']", "content")
  return og ~= "" and string_trim(og) or nil
end

-- ── Chapter list (POST AJAX) ──────────────────────────────────────────────────

function getChapterList(bookUrl)
  -- Extract series ID from the URL: /series/12345/title/
  local seriesId = string.match(bookUrl, "/series/(%d+)/")
  if not seriesId then
    log_error("scribblehub: cannot extract seriesId from " .. bookUrl)
    show_error("ScribbleHub", "The book URL is invalid (it does not contain a series number).")
    return nil
  end

  local ajaxUrl = baseUrl .. "wp-admin/admin-ajax.php"
  local body = "action=wi_getreleases_pagination&pagenum=-1&mypostid=" .. seriesId

  local r = http_post(ajaxUrl, body, {
    headers = {
      ["Content-Type"]    = "application/x-www-form-urlencoded",
      ["X-Requested-With"] = "XMLHttpRequest",
      ["Origin"]          = baseUrl:gsub("/$", ""),
      ["Referer"]         = bookUrl,
      ["Accept"]          = "*/*",
    }
  })
  if not r.success then
    log_error("scribblehub: AJAX failed " .. tostring(r.code))
    return nil
  end

  -- Each .toc_w row may also contain the author profile link (the home
  -- "Latest Releases" widget reuses the class). Prefer the row's own
  -- a.toc_a, then fall back to any href containing "/chapter/".
  local chapters = {}
  for _, row in ipairs(html_select(r.body, ".toc_w")) do
    local chLink = html_select_first(row.html, "a.toc_a[href]")
    if not chLink then
      for _, a in ipairs(html_select(row.html, "a[href]")) do
        if string.find(a.href or "", "/chapter/", 1, true) then
          chLink = a
          break
        end
      end
    end
    if chLink then
      local chUrl = absUrl(chLink.href)
      local t = string_trim(chLink.text)
      if chUrl ~= "" and t ~= "" then
        table.insert(chapters, { title = t, url = chUrl })
      end
    end
  end

  -- The API returns newest-first; reverse to oldest-first.
  if #chapters == 0 then
    log_error("scribblehub: 0 chapters for series " .. seriesId)
    show_error("ScribbleHub", "The chapter list is empty; the page may have changed or failed to load.")
    return nil
  end

  local reversed = {}
  for i = #chapters, 1, -1 do table.insert(reversed, chapters[i]) end
  return reversed
end

-- ── Update hash ───────────────────────────────────────────────────────────────

function getChapterListHash(bookUrl)
  -- Direct http_get (fresh), with a random jitter before the request: a
  -- library-wide refresh calls this for every book at once, which used to
  -- trigger rate limiting from the site.
  sleep(math.random(400, 2500))
  local r = http_get(bookUrl)
  if not r.success then return nil end
  return findStatusLine(r.body)
end

-- ── Chapter text ──────────────────────────────────────────────────────────────

function getChapterText(html, url)
  html = html or ""
  local cleaned = html_remove(html, "script", ".modern_chapter_ad", "div.modern_chapter_ad")
  local el = html_select_first(cleaned, "#chp_raw")
  if not el then
    log_error("scribblehub: chapter text container missing: " .. tostring(url))
    show_error("ScribbleHub", "The chapter page does not contain the chapter text. It may be paid or locked, or the page layout changed.", url)
    return ""
  end
  local text = applyStandardContentTransforms(html_text(el.html))
  if text == "" then
    log_error("scribblehub: empty chapter text: " .. tostring(url))
    show_error("ScribbleHub", "The chapter page does not contain the chapter text. It may be paid or locked, or the page layout changed.", url)
    return ""
  end
  return text
end

-- ── Genres on the book page ───────────────────────────────────────────────────

function getBookGenres(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return {} end
  -- Trim and dedupe while keeping site order (shared meta lib).
  return LIB("meta").collectGenres(html_select(body, ".fic_genre"))
end

-- ── Status and update date ────────────────────────────────────────────────────

-- Normalize an absolute date "Mon D, YYYY" / "Mon D, YYYY H:MM AM" to
-- YYYY-MM-DD. Missing or unrecognized -> nil.

function getBookStatus(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return nil end
  local txt = findStatusLine(body)
  if not txt then return nil end
  local status = string.match(txt, "^(.-)%s*%-%s*Updated")
  if not status then return nil end
  return LIB("meta").status(status)
end

-- The update date lives in the same outer span as the status; the engine
-- cannot select [title^=...] through its selector, so take the date from
-- the span text and normalize it to YYYY-MM-DD.
function getBookLastUpdate(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return nil end
  local txt = findStatusLine(body)
  if not txt then return nil end
  local raw = string.match(txt, "Updated%s+(.+)$")
  if not raw then return nil end
  return normalizeDate(raw) or normalizeRelativeDate(raw)
end

-- Confirmed on live HTML: #chk_ficrate .fic_rate_logged carries the computed
-- value in a "rating" attribute ("4.6"); no star parsing needed.
function getBookRating(bookUrl)
  local body = fetchPage(bookUrl)
  if not body then return nil end
  local v = html_attr(body, "#chk_ficrate .fic_rate_logged", "rating")
  return v ~= "" and v or nil
end

-- ── Filter list ───────────────────────────────────────────────────────────────

-- The 764 real tags and their numeric IDs, confirmed in the hidden
-- <select class="tagsalledit_include"> of the real Series Finder form. Too
-- many for checkboxes, so they use tag_input with the same table for
-- include and exclude.
local ALL_TAGS = {
  { value = "119", label = "Abandoned Children" },
  { value = "120", label = "Ability Steal" },
  { value = "121", label = "Absent Parents" },
  { value = "122", label = "Abusive Characters" },
  { value = "123", label = "Academy" },
  { value = "124", label = "Accelerated Growth" },
  { value = "125", label = "Acting" },
  { value = "137", label = "Adopted Children" },
  { value = "138", label = "Adopted Protagonist" },
  { value = "139", label = "Adultery" },
  { value = "140", label = "Adventurers" },
  { value = "141", label = "Affair" },
  { value = "142", label = "Age Progression" },
  { value = "143", label = "Age Regression" },
  { value = "144", label = "Aggressive Characters" },
  { value = "145", label = "Alchemy" },
  { value = "146", label = "Aliens" },
  { value = "147", label = "All-Girls School" },
  { value = "148", label = "Alternate World" },
  { value = "149", label = "Amnesia" },
  { value = "150", label = "Amusement Park" },
  { value = "152", label = "Ancient China" },
  { value = "153", label = "Ancient Times" },
  { value = "154", label = "Androgynous Characters" },
  { value = "155", label = "Androids" },
  { value = "156", label = "Angels" },
  { value = "157", label = "Animal Characteristics" },
  { value = "158", label = "Animal Rearing" },
  { value = "159", label = "Anti-Magic" },
  { value = "160", label = "Anti-social Protagonist" },
  { value = "161", label = "Antihero Protagonist" },
  { value = "162", label = "Antique Shop" },
  { value = "163", label = "Apartment Life" },
  { value = "164", label = "Apathetic Protagonist" },
  { value = "165", label = "Apocalypse" },
  { value = "166", label = "Appearance Changes" },
  { value = "167", label = "Appearance Different from Actual Age" },
  { value = "168", label = "Archery" },
  { value = "169", label = "Aristocracy" },
  { value = "170", label = "Arms Dealers" },
  { value = "171", label = "Army" },
  { value = "172", label = "Army Building" },
  { value = "173", label = "Arranged Marriage" },
  { value = "174", label = "Arrogant Characters" },
  { value = "175", label = "Artifact Crafting" },
  { value = "176", label = "Artifacts" },
  { value = "177", label = "Artificial Intelligence" },
  { value = "178", label = "Artists" },
  { value = "179", label = "Assassins" },
  { value = "180", label = "Astrologers" },
  { value = "181", label = "Autism" },
  { value = "182", label = "Automatons" },
  { value = "183", label = "Average-looking Protagonist" },
  { value = "185", label = "Awkward Protagonist" },
  { value = "186", label = "Bands" },
  { value = "187", label = "Based on a Movie" },
  { value = "188", label = "Based on a Song" },
  { value = "190", label = "Based on a Video Game" },
  { value = "191", label = "Based on a Visual Novel" },
  { value = "192", label = "Based on an Anime" },
  { value = "193", label = "Battle Academy" },
  { value = "194", label = "Battle Competition" },
  { value = "195", label = "BDSM" },
  { value = "196", label = "Beast Companions" },
  { value = "197", label = "Beastkin" },
  { value = "198", label = "Beasts" },
  { value = "199", label = "Beautiful Couple" },
  { value = "200", label = "Beautiful Female Lead" },
  { value = "202", label = "Betrayal" },
  { value = "203", label = "Bickering Couple" },
  { value = "204", label = "Biochip" },
  { value = "205", label = "Biography" },
  { value = "206", label = "Bisexual Protagonist" },
  { value = "207", label = "Black Belly" },
  { value = "208", label = "Blackmail" },
  { value = "209", label = "Blacksmith" },
  { value = "210", label = "Blind Dates" },
  { value = "211", label = "Blind Protagonist" },
  { value = "212", label = "Blood Manipulation" },
  { value = "213", label = "Bloodlines" },
  { value = "214", label = "Body Swap" },
  { value = "215", label = "Body Tempering" },
  { value = "216", label = "Body-double" },
  { value = "217", label = "Bodyguards" },
  { value = "218", label = "Books" },
  { value = "219", label = "Bookworm" },
  { value = "220", label = "Boss-Subordinate Relationship" },
  { value = "760", label = "Boy's Love Subplot" },
  { value = "221", label = "Brainwashing" },
  { value = "223", label = "Broken Engagement" },
  { value = "224", label = "Brother Complex" },
  { value = "225", label = "Brotherhood" },
  { value = "226", label = "Buddhism" },
  { value = "227", label = "Bullying" },
  { value = "228", label = "Business Management" },
  { value = "229", label = "Businessmen" },
  { value = "230", label = "Butlers" },
  { value = "231", label = "Calm Protagonist" },
  { value = "232", label = "Cannibalism" },
  { value = "233", label = "Card Games" },
  { value = "234", label = "Carefree Protagonist" },
  { value = "235", label = "Caring Protagonist" },
  { value = "236", label = "Cautious Protagonist" },
  { value = "237", label = "Celebrities" },
  { value = "238", label = "Character Growth" },
  { value = "239", label = "Charismatic Protagonist" },
  { value = "240", label = "Charming Protagonist" },
  { value = "241", label = "Chat Rooms" },
  { value = "20892", label = "Cheating" },
  { value = "242", label = "Cheats" },
  { value = "243", label = "Chefs" },
  { value = "244", label = "Child Abuse" },
  { value = "245", label = "Child Protagonist" },
  { value = "246", label = "Childcare" },
  { value = "247", label = "Childhood Friends" },
  { value = "248", label = "Childhood Love" },
  { value = "249", label = "Childhood Promise" },
  { value = "250", label = "Childish Protagonist" },
  { value = "251", label = "Chuunibyou" },
  { value = "252", label = "Clan Building" },
  { value = "253", label = "Classic" },
  { value = "254", label = "Clever Protagonist" },
  { value = "255", label = "Clingy Lover" },
  { value = "256", label = "Clones" },
  { value = "257", label = "Clubs" },
  { value = "258", label = "Clumsy Love Interests" },
  { value = "259", label = "Co-Workers" },
  { value = "260", label = "Cohabitation" },
  { value = "261", label = "Cold Love Interests" },
  { value = "262", label = "Cold Protagonist" },
  { value = "263", label = "Collection of Short Stories" },
  { value = "264", label = "College/University" },
  { value = "265", label = "Coma" },
  { value = "266", label = "Comedic Undertone" },
  { value = "267", label = "Coming of Age" },
  { value = "268", label = "Complex Family Relationships" },
  { value = "269", label = "Conditional Power" },
  { value = "270", label = "Confident Protagonist" },
  { value = "271", label = "Confinement" },
  { value = "272", label = "Conflicting Loyalties" },
  { value = "273", label = "Conspiracies" },
  { value = "274", label = "Contracts" },
  { value = "275", label = "Cooking" },
  { value = "276", label = "Corruption" },
  { value = "277", label = "Cosmic Wars" },
  { value = "278", label = "Cosplay" },
  { value = "279", label = "Couple Growth" },
  { value = "280", label = "Court Official" },
  { value = "281", label = "Cousins" },
  { value = "282", label = "Cowardly Protagonist" },
  { value = "283", label = "Crafting" },
  { value = "1534", label = "Crazy Protagonist" },
  { value = "284", label = "Crime" },
  { value = "285", label = "Criminals" },
  { value = "286", label = "Cross-dressing" },
  { value = "287", label = "Crossover" },
  { value = "288", label = "Cruel Characters" },
  { value = "289", label = "Cryostasis" },
  { value = "290", label = "Cultivation" },
  { value = "292", label = "Cunning Protagonist" },
  { value = "293", label = "Curious Protagonist" },
  { value = "294", label = "Curses" },
  { value = "295", label = "Cute Children" },
  { value = "296", label = "Cute Protagonist" },
  { value = "297", label = "Cute Story" },
  { value = "960", label = "Cyberpunk" },
  { value = "298", label = "Dancers" },
  { value = "299", label = "Dao Companion" },
  { value = "300", label = "Dao Comprehension" },
  { value = "301", label = "Daoism" },
  { value = "302", label = "Dark" },
  { value = "303", label = "Dead Protagonist" },
  { value = "304", label = "Death" },
  { value = "305", label = "Death of Loved Ones" },
  { value = "306", label = "Debts" },
  { value = "307", label = "Delinquents" },
  { value = "308", label = "Delusions" },
  { value = "309", label = "Demi-Humans" },
  { value = "310", label = "Demon Lord" },
  { value = "311", label = "Demonic Cultivation Technique" },
  { value = "312", label = "Demons" },
  { value = "313", label = "Dense Protagonist" },
  { value = "314", label = "Depictions of Cruelty" },
  { value = "315", label = "Depression" },
  { value = "316", label = "Destiny" },
  { value = "317", label = "Detectives" },
  { value = "318", label = "Determined Protagonist" },
  { value = "319", label = "Devoted Love Interests" },
  { value = "320", label = "Different Social Status" },
  { value = "321", label = "Disabilities" },
  { value = "322", label = "Discrimination" },
  { value = "323", label = "Disfigurement" },
  { value = "324", label = "Dishonest Protagonist" },
  { value = "325", label = "Distrustful Protagonist" },
  { value = "326", label = "Divination" },
  { value = "327", label = "Divine Protection" },
  { value = "328", label = "Divorce" },
  { value = "329", label = "Doctors" },
  { value = "330", label = "Dolls/Puppets" },
  { value = "331", label = "Domestic Affairs" },
  { value = "332", label = "Doting Love Interests" },
  { value = "333", label = "Doting Older Siblings" },
  { value = "334", label = "Doting Parents" },
  { value = "335", label = "Dragon Riders" },
  { value = "336", label = "Dragon Slayers" },
  { value = "337", label = "Dragons" },
  { value = "338", label = "Dreams" },
  { value = "339", label = "Drugs" },
  { value = "340", label = "Druids" },
  { value = "341", label = "Dungeon Master" },
  { value = "342", label = "Dungeons" },
  { value = "343", label = "Dwarfs" },
  { value = "344", label = "Dystopia" },
  { value = "345", label = "e-Sports" },
  { value = "346", label = "Early Romance" },
  { value = "347", label = "Earth Invasion" },
  { value = "348", label = "Easy Going Life" },
  { value = "349", label = "Economics" },
  { value = "350", label = "Editors" },
  { value = "351", label = "Eidetic Memory" },
  { value = "352", label = "Elderly Protagonist" },
  { value = "353", label = "Elemental Magic" },
  { value = "354", label = "Elves" },
  { value = "355", label = "Emotionally Weak Protagonist" },
  { value = "356", label = "Empires" },
  { value = "357", label = "Enemies Become Allies" },
  { value = "358", label = "Enemies Become Lovers" },
  { value = "359", label = "Engagement" },
  { value = "360", label = "Engineer" },
  { value = "361", label = "Enlightenment" },
  { value = "362", label = "Episodic" },
  { value = "363", label = "Eunuch" },
  { value = "364", label = "European Ambience" },
  { value = "365", label = "Evil Gods" },
  { value = "366", label = "Evil Organizations" },
  { value = "367", label = "Evil Protagonist" },
  { value = "368", label = "Evil Religions" },
  { value = "369", label = "Evolution" },
  { value = "370", label = "Exhibitionism" },
  { value = "371", label = "Exorcism" },
  { value = "372", label = "Eye Powers" },
  { value = "373", label = "Fairies" },
  { value = "374", label = "Fallen Angels" },
  { value = "375", label = "Fallen Nobility" },
  { value = "376", label = "Familial Love" },
  { value = "377", label = "Familiars" },
  { value = "378", label = "Family" },
  { value = "379", label = "Family Business" },
  { value = "380", label = "Family Conflict" },
  { value = "381", label = "Famous Parents" },
  { value = "382", label = "Famous Protagonist" },
  { value = "383", label = "Fanaticism" },
  { value = "385", label = "Fantasy Creatures" },
  { value = "386", label = "Fantasy World" },
  { value = "387", label = "Farming" },
  { value = "388", label = "Fast Cultivation" },
  { value = "389", label = "Fast Learner" },
  { value = "390", label = "Fat Protagonist" },
  { value = "391", label = "Fat to Fit" },
  { value = "392", label = "Fated Lovers" },
  { value = "393", label = "Fearless Protagonist" },
  { value = "395", label = "Female Master" },
  { value = "396", label = "Female Protagonist" },
  { value = "397", label = "Female to Male" },
  { value = "398", label = "Feng Shui" },
  { value = "399", label = "Firearms" },
  { value = "400", label = "First Love" },
  { value = "401", label = "First-time Intercourse" },
  { value = "402", label = "Flashbacks" },
  { value = "403", label = "Fleet Battles" },
  { value = "404", label = "Folklore" },
  { value = "405", label = "Forced into a Relationship" },
  { value = "406", label = "Forced Living Arrangements" },
  { value = "407", label = "Forced Marriage" },
  { value = "408", label = "Forgetful Protagonist" },
  { value = "409", label = "Former Hero" },
  { value = "1150", label = "Fourth Wall" },
  { value = "410", label = "Fox Spirits" },
  { value = "411", label = "Friends Become Enemies" },
  { value = "412", label = "Friendship" },
  { value = "413", label = "Fujoshi" },
  { value = "414", label = "Futanari" },
  { value = "415", label = "Futuristic Setting" },
  { value = "416", label = "Galge" },
  { value = "417", label = "Gambling" },
  { value = "418", label = "Game Elements" },
  { value = "419", label = "Game Ranking System" },
  { value = "420", label = "Gamers" },
  { value = "421", label = "Gangs" },
  { value = "422", label = "Gate to Another World" },
  { value = "423", label = "Genderless Protagonist" },
  { value = "424", label = "Generals" },
  { value = "425", label = "Genetic Modifications" },
  { value = "426", label = "Genies" },
  { value = "427", label = "Genius Protagonist" },
  { value = "428", label = "Ghosts" },
  { value = "759", label = "Girl's Love Subplot" },
  { value = "429", label = "Gladiators" },
  { value = "430", label = "Glasses-wearing Love Interests" },
  { value = "431", label = "Glasses-wearing Protagonist" },
  { value = "432", label = "Goblins" },
  { value = "433", label = "God Protagonist" },
  { value = "434", label = "God-human Relationship" },
  { value = "435", label = "Goddesses" },
  { value = "436", label = "Godly Powers" },
  { value = "437", label = "Gods" },
  { value = "438", label = "Golems" },
  { value = "439", label = "Gore" },
  { value = "440", label = "Grave Keepers" },
  { value = "441", label = "Grinding" },
  { value = "442", label = "Guardian Relationship" },
  { value = "443", label = "Guilds" },
  { value = "444", label = "Gunfighters" },
  { value = "445", label = "Hackers" },
  { value = "446", label = "Half-human Protagonist" },
  { value = "447", label = "Handjob" },
  { value = "448", label = "Handsome Male Lead" },
  { value = "449", label = "Hard-Working Protagonist" },
  { value = "450", label = "Harem-seeking Protagonist" },
  { value = "451", label = "Harsh Training" },
  { value = "452", label = "Hated Protagonist" },
  { value = "453", label = "Healers" },
  { value = "942", label = "Healing" },
  { value = "454", label = "Heartwarming" },
  { value = "455", label = "Heaven" },
  { value = "456", label = "Heavenly Tribulation" },
  { value = "457", label = "Hell" },
  { value = "458", label = "Helpful Protagonist" },
  { value = "459", label = "Herbalist" },
  { value = "460", label = "Heroes" },
  { value = "461", label = "Heterochromia" },
  { value = "462", label = "Hidden Abilities" },
  { value = "463", label = "Hiding True Abilities" },
  { value = "464", label = "Hiding True Identity" },
  { value = "465", label = "Hikikomori" },
  { value = "466", label = "Homunculus" },
  { value = "467", label = "Honest Protagonist" },
  { value = "468", label = "Hospital" },
  { value = "469", label = "Hot-blooded Protagonist" },
  { value = "470", label = "Human Experimentation" },
  { value = "471", label = "Human Weapon" },
  { value = "472", label = "Human-Nonhuman Relationship" },
  { value = "473", label = "Humanoid Protagonist" },
  { value = "474", label = "Hunters" },
  { value = "475", label = "Hypnotism" },
  { value = "476", label = "Identity Crisis" },
  { value = "477", label = "Imaginary Friend" },
  { value = "478", label = "Immortals" },
  { value = "479", label = "Imperial Harem" },
  { value = "480", label = "Incest" },
  { value = "481", label = "Incubus" },
  { value = "482", label = "Indecisive Protagonist" },
  { value = "483", label = "Industrialization" },
  { value = "484", label = "Inferiority Complex" },
  { value = "485", label = "Inheritance" },
  { value = "486", label = "Inscriptions" },
  { value = "487", label = "Insects" },
  { value = "488", label = "Interconnected Storylines" },
  { value = "489", label = "Interdimensional Travel" },
  { value = "490", label = "Introverted Protagonist" },
  { value = "491", label = "Investigations" },
  { value = "492", label = "Invisibility" },
  { value = "493", label = "Jack of All Trades" },
  { value = "494", label = "Jealousy" },
  { value = "495", label = "Jiangshi" },
  { value = "496", label = "Jobless Class" },
  { value = "498", label = "Kidnappings" },
  { value = "499", label = "Kind Love Interests" },
  { value = "500", label = "Kingdom Building" },
  { value = "501", label = "Kingdoms" },
  { value = "502", label = "Knights" },
  { value = "503", label = "Kuudere" },
  { value = "504", label = "Lack of Common Sense" },
  { value = "505", label = "Language Barrier" },
  { value = "506", label = "Late Romance" },
  { value = "507", label = "Lawyers" },
  { value = "508", label = "Lazy Protagonist" },
  { value = "509", label = "Leadership" },
  { value = "510", label = "Legends" },
  { value = "511", label = "Level System" },
  { value = "512", label = "Library" },
  { value = "513", label = "Limited Lifespan" },
  { value = "514", label = "Living Abroad" },
  { value = "515", label = "Living Alone" },
  { value = "516", label = "Loli" },
  { value = "517", label = "Loneliness" },
  { value = "518", label = "Loner Protagonist" },
  { value = "519", label = "Long Separations" },
  { value = "520", label = "Long-distance Relationship" },
  { value = "521", label = "Lost Civilizations" },
  { value = "522", label = "Lottery" },
  { value = "523", label = "Love at First Sight" },
  { value = "524", label = "Love Interest Falls in Love First" },
  { value = "525", label = "Love Rivals" },
  { value = "526", label = "Love Triangles" },
  { value = "527", label = "Lovers Reunited" },
  { value = "528", label = "Low-key Protagonist" },
  { value = "529", label = "Loyal Subordinates" },
  { value = "530", label = "Lucky Protagonist" },
  { value = "531", label = "Magic" },
  { value = "532", label = "Magic Beasts" },
  { value = "533", label = "Magic Formations" },
  { value = "534", label = "Magical Girls" },
  { value = "535", label = "Magical Space" },
  { value = "536", label = "Magical Technology" },
  { value = "537", label = "Maids" },
  { value = "538", label = "Male Protagonist" },
  { value = "539", label = "Male to Female" },
  { value = "540", label = "Male Yandere" },
  { value = "541", label = "Management" },
  { value = "542", label = "Mangaka" },
  { value = "543", label = "Manipulative Characters" },
  { value = "544", label = "Manly Gay Couple" },
  { value = "545", label = "Marriage" },
  { value = "546", label = "Marriage of Convenience" },
  { value = "547", label = "Martial Spirits" },
  { value = "548", label = "Masochistic Characters" },
  { value = "549", label = "Master-Disciple Relationship" },
  { value = "550", label = "Master-Servant Relationship" },
  { value = "551", label = "Masturbation" },
  { value = "552", label = "Matriarchy" },
  { value = "553", label = "Mature Protagonist" },
  { value = "554", label = "Medical Knowledge" },
  { value = "555", label = "Medieval" },
  { value = "556", label = "Mercenaries" },
  { value = "557", label = "Merchants" },
  { value = "558", label = "Military" },
  { value = "559", label = "Mind Break" },
  { value = "560", label = "Mind Control" },
  { value = "561", label = "Misandry" },
  { value = "562", label = "Mismatched Couple" },
  { value = "563", label = "Misunderstandings" },
  { value = "564", label = "MMORPG" },
  { value = "565", label = "Mob Protagonist" },
  { value = "566", label = "Models" },
  { value = "567", label = "Modern Day" },
  { value = "1268", label = "Modern Fantasy" },
  { value = "568", label = "Modern Knowledge" },
  { value = "1536", label = "Modern Time" },
  { value = "569", label = "Money Grubber" },
  { value = "570", label = "Monster Girls" },
  { value = "571", label = "Monster Society" },
  { value = "572", label = "Monster Tamer" },
  { value = "573", label = "Monsters" },
  { value = "574", label = "Movies" },
  { value = "575", label = "Mpreg" },
  { value = "576", label = "Multiple Identities" },
  { value = "577", label = "Multiple Personalities" },
  { value = "578", label = "Multiple POV" },
  { value = "579", label = "Multiple Protagonists" },
  { value = "580", label = "Multiple Realms" },
  { value = "581", label = "Multiple Reincarnated Individuals" },
  { value = "582", label = "Multiple Timelines" },
  { value = "583", label = "Multiple Transported Individuals" },
  { value = "584", label = "Murders" },
  { value = "585", label = "Music" },
  { value = "586", label = "Mutated Creatures" },
  { value = "587", label = "Mutations" },
  { value = "588", label = "Mute Character" },
  { value = "589", label = "Mysterious Family Background" },
  { value = "590", label = "Mysterious Illness" },
  { value = "591", label = "Mysterious Past" },
  { value = "592", label = "Mystery Solving" },
  { value = "593", label = "Mythical Beasts" },
  { value = "594", label = "Mythology" },
  { value = "595", label = "Naive Protagonist" },
  { value = "596", label = "Narcissistic Protagonist" },
  { value = "597", label = "Nationalism" },
  { value = "598", label = "Near-Death Experience" },
  { value = "599", label = "Necromancer" },
  { value = "600", label = "Neet" },
  { value = "601", label = "Netorare" },
  { value = "602", label = "Netorase" },
  { value = "603", label = "Netori" },
  { value = "604", label = "Nightmares" },
  { value = "605", label = "Ninjas" },
  { value = "606", label = "Nobles" },
  { value = "1428", label = "Non-human Protagonist" },
  { value = "607", label = "Non-humanoid Protagonist" },
  { value = "608", label = "Non-linear Storytelling" },
  { value = "609", label = "Nudity" },
  { value = "610", label = "Nurses" },
  { value = "611", label = "Obsessive Love" },
  { value = "612", label = "Office Romance" },
  { value = "613", label = "Older Love Interests" },
  { value = "614", label = "Omegaverse" },
  { value = "615", label = "Oneshot" },
  { value = "616", label = "Online Romance" },
  { value = "617", label = "Onmyouji" },
  { value = "618", label = "Orcs" },
  { value = "619", label = "Organized Crime" },
  { value = "621", label = "Orphans" },
  { value = "622", label = "Otaku" },
  { value = "623", label = "Otome Game" },
  { value = "624", label = "Outcasts" },
  { value = "625", label = "Outdoor Intercourse" },
  { value = "626", label = "Outer Space" },
  { value = "627", label = "Overpowered Protagonist" },
  { value = "628", label = "Overprotective Siblings" },
  { value = "629", label = "Pacifist Protagonist" },
  { value = "630", label = "Paizuri" },
  { value = "1037", label = "Pansexual Protagonist" },
  { value = "631", label = "Parallel Worlds" },
  { value = "632", label = "Parasites" },
  { value = "633", label = "Parent Complex" },
  { value = "634", label = "Parody" },
  { value = "635", label = "Part-Time Job" },
  { value = "636", label = "Past Plays a Big Role" },
  { value = "637", label = "Past Trauma" },
  { value = "638", label = "Persistent Love Interests" },
  { value = "639", label = "Personality Changes" },
  { value = "640", label = "Perverted Protagonist" },
  { value = "641", label = "Pets" },
  { value = "642", label = "Pharmacist" },
  { value = "643", label = "Philosophical" },
  { value = "644", label = "Phobias" },
  { value = "645", label = "Phoenixes" },
  { value = "646", label = "Photography" },
  { value = "647", label = "Pill Based Cultivation" },
  { value = "648", label = "Pill Concocting" },
  { value = "649", label = "Pilots" },
  { value = "650", label = "Pirates" },
  { value = "651", label = "Playboys" },
  { value = "652", label = "Playful Protagonist" },
  { value = "653", label = "Poetry" },
  { value = "654", label = "Poisons" },
  { value = "655", label = "Police" },
  { value = "656", label = "Polite Protagonist" },
  { value = "657", label = "Politics" },
  { value = "658", label = "Polyandry" },
  { value = "659", label = "Polygamy" },
  { value = "660", label = "Poor Protagonist" },
  { value = "661", label = "Poor to Rich" },
  { value = "662", label = "Popular Love Interests" },
  { value = "663", label = "Possession" },
  { value = "664", label = "Possessive Characters" },
  { value = "665", label = "Post-apocalyptic" },
  { value = "666", label = "Power Couple" },
  { value = "667", label = "Power Struggle" },
  { value = "668", label = "Pragmatic Protagonist" },
  { value = "669", label = "Precognition" },
  { value = "670", label = "Pregnancy" },
  { value = "671", label = "Pretend Lovers" },
  { value = "672", label = "Previous Life Talent" },
  { value = "673", label = "Priestesses" },
  { value = "674", label = "Priests" },
  { value = "675", label = "Prison" },
  { value = "676", label = "Proactive Protagonist" },
  { value = "677", label = "Programmer" },
  { value = "678", label = "Prophecies" },
  { value = "679", label = "Prostitutes" },
  { value = "680", label = "Protagonist Falls in Love First" },
  { value = "681", label = "Protagonist Loyal to Love Interest" },
  { value = "682", label = "Protagonist Strong from the Start" },
  { value = "683", label = "Protagonist with Multiple Bodies" },
  { value = "684", label = "Psychic Powers" },
  { value = "685", label = "Psychopaths" },
  { value = "686", label = "Puppeteers" },
  { value = "687", label = "Quiet Characters" },
  { value = "688", label = "Quirky Characters" },
  { value = "689", label = "R-15" },
  { value = "690", label = "R-18" },
  { value = "691", label = "Race Change" },
  { value = "692", label = "Racism" },
  { value = "693", label = "Rape" },
  { value = "695", label = "Rebellion" },
  { value = "696", label = "Reincarnated as a Monster" },
  { value = "697", label = "Reincarnated as an Object" },
  { value = "698", label = "Reincarnated into a Game World" },
  { value = "699", label = "Reincarnated into Another World" },
  { value = "700", label = "Reincarnation" },
  { value = "701", label = "Religions" },
  { value = "702", label = "Reluctant Protagonist" },
  { value = "703", label = "Reporters" },
  { value = "704", label = "Restaurant" },
  { value = "705", label = "Resurrection" },
  { value = "706", label = "Returning from Another World" },
  { value = "707", label = "Revenge" },
  { value = "708", label = "Reverse Harem" },
  { value = "709", label = "Reverse Rape" },
  { value = "710", label = "Rich to Poor" },
  { value = "711", label = "Righteous Protagonist" },
  { value = "712", label = "Rivalry" },
  { value = "713", label = "Romantic Subplot" },
  { value = "714", label = "Roommates" },
  { value = "715", label = "Royalty" },
  { value = "1089", label = "RPG" },
  { value = "716", label = "Ruthless Protagonist" },
  { value = "717", label = "Sadistic Characters" },
  { value = "718", label = "Saints" },
  { value = "719", label = "Salaryman" },
  { value = "720", label = "Samurai" },
  { value = "1976", label = "Satire" },
  { value = "721", label = "Saving the World" },
  { value = "722", label = "Scheming" },
  { value = "723", label = "Schizophrenia" },
  { value = "724", label = "Scientists" },
  { value = "725", label = "Sculptors" },
  { value = "726", label = "Sealed Power" },
  { value = "727", label = "Second Chance" },
  { value = "728", label = "Secret Crush" },
  { value = "729", label = "Secret Identity" },
  { value = "730", label = "Secret Organizations" },
  { value = "731", label = "Secret Relationship" },
  { value = "732", label = "Secretive Protagonist" },
  { value = "733", label = "Secrets" },
  { value = "734", label = "Sect Development" },
  { value = "735", label = "Seduction" },
  { value = "736", label = "Seeing Things Other Humans Can't" },
  { value = "737", label = "Selfish Protagonist" },
  { value = "738", label = "Selfless Protagonist" },
  { value = "739", label = "Seme Protagonist" },
  { value = "740", label = "Senpai-Kouhai Relationship" },
  { value = "741", label = "Sentient Objects" },
  { value = "742", label = "Sentimental Protagonist" },
  { value = "743", label = "Serial Killers" },
  { value = "744", label = "Servants" },
  { value = "745", label = "Seven Deadly Sins" },
  { value = "746", label = "Seven Virtues" },
  { value = "747", label = "Sex Friends" },
  { value = "749", label = "Sexual Abuse" },
  { value = "750", label = "Sexual Cultivation Technique" },
  { value = "751", label = "Shameless Protagonist" },
  { value = "752", label = "Shapeshifters" },
  { value = "753", label = "Sharing A Body" },
  { value = "754", label = "Sharp-tongued Characters" },
  { value = "755", label = "Shield User" },
  { value = "756", label = "Shikigami" },
  { value = "757", label = "Short Story" },
  { value = "758", label = "Shota" },
  { value = "761", label = "Showbiz" },
  { value = "762", label = "Shy Characters" },
  { value = "763", label = "Sibling Rivalry" },
  { value = "765", label = "Siblings" },
  { value = "764", label = "Siblings Care" },
  { value = "766", label = "Siblings Not Related by Blood" },
  { value = "767", label = "Sickly Characters" },
  { value = "768", label = "Sign Language" },
  { value = "769", label = "Singers" },
  { value = "770", label = "Single Parent" },
  { value = "771", label = "Sister Complex" },
  { value = "772", label = "Skill Assimilation" },
  { value = "773", label = "Skill Books" },
  { value = "774", label = "Skill Creation" },
  { value = "775", label = "Slave Harem" },
  { value = "776", label = "Slave Protagonist" },
  { value = "777", label = "Slaves" },
  { value = "778", label = "Sleeping" },
  { value = "779", label = "Slow Growth at Start" },
  { value = "780", label = "Slow Romance" },
  { value = "781", label = "Smart Couple" },
  { value = "782", label = "Social Outcasts" },
  { value = "783", label = "Soldiers" },
  { value = "784", label = "Soul Power" },
  { value = "785", label = "Souls" },
  { value = "786", label = "Spatial Manipulation" },
  { value = "787", label = "Spear Wielder" },
  { value = "788", label = "Special Abilities" },
  { value = "497", label = "Special Forces" },
  { value = "789", label = "Spies" },
  { value = "790", label = "Spirit Advisor" },
  { value = "791", label = "Spirit Users" },
  { value = "792", label = "Spirits" },
  { value = "793", label = "Stalkers" },
  { value = "794", label = "Stockholm Syndrome" },
  { value = "795", label = "Stoic Characters" },
  { value = "796", label = "Store Owner" },
  { value = "797", label = "Straight Seme" },
  { value = "798", label = "Straight Uke" },
  { value = "799", label = "Strategic Battles" },
  { value = "800", label = "Strategist" },
  { value = "801", label = "Strength-based Social Hierarchy" },
  { value = "802", label = "Strong Love Interests" },
  { value = "803", label = "Strong to Stronger" },
  { value = "804", label = "Stubborn Protagonist" },
  { value = "805", label = "Student Council" },
  { value = "806", label = "Student-Teacher Relationship" },
  { value = "807", label = "Subtle Romance" },
  { value = "808", label = "Succubus" },
  { value = "809", label = "Sudden Strength Gain" },
  { value = "810", label = "Sudden Wealth" },
  { value = "811", label = "Suicides" },
  { value = "812", label = "Summoned Hero" },
  { value = "813", label = "Summoning Magic" },
  { value = "44746", label = "Superheroes" },
  { value = "814", label = "Survival" },
  { value = "815", label = "Survival Game" },
  { value = "816", label = "Sword And Magic" },
  { value = "817", label = "Sword Wielder" },
  { value = "818", label = "System Administrator" },
  { value = "819", label = "Teachers" },
  { value = "820", label = "Teamwork" },
  { value = "821", label = "Technological Gap" },
  { value = "822", label = "Tentacles" },
  { value = "823", label = "Terminal Illness" },
  { value = "824", label = "Terrorists" },
  { value = "825", label = "Thieves" },
  { value = "826", label = "Threesome" },
  { value = "827", label = "Thriller" },
  { value = "828", label = "Time Loop" },
  { value = "829", label = "Time Manipulation" },
  { value = "830", label = "Time Paradox" },
  { value = "831", label = "Time Skip" },
  { value = "832", label = "Time Travel" },
  { value = "833", label = "Timid Protagonist" },
  { value = "834", label = "Tomboyish Female Lead" },
  { value = "835", label = "Torture" },
  { value = "836", label = "Toys" },
  { value = "837", label = "Tragic Past" },
  { value = "838", label = "Transformation Ability" },
  { value = "1088", label = "Transgender" },
  { value = "839", label = "Transmigration" },
  { value = "840", label = "Transplanted Memories" },
  { value = "841", label = "Transported into a Game World" },
  { value = "842", label = "Transported into Another World" },
  { value = "843", label = "Transported Modern Structure" },
  { value = "844", label = "Trap" },
  { value = "845", label = "Tribal Society" },
  { value = "846", label = "Trickster" },
  { value = "1071", label = "Trolls" },
  { value = "847", label = "Tsundere" },
  { value = "848", label = "Twins" },
  { value = "849", label = "Twisted Personality" },
  { value = "850", label = "Ugly Protagonist" },
  { value = "851", label = "Ugly to Beautiful" },
  { value = "852", label = "Unconditional Love" },
  { value = "853", label = "Underestimated Protagonist" },
  { value = "854", label = "Unique Cultivation Technique" },
  { value = "855", label = "Unique Weapon User" },
  { value = "856", label = "Unique Weapons" },
  { value = "857", label = "Unlucky Protagonist" },
  { value = "858", label = "Unreliable Narrator" },
  { value = "859", label = "Unrequited Love" },
  { value = "860", label = "Valkyries" },
  { value = "861", label = "Vampires" },
  { value = "862", label = "Villainess Noble Girls" },
  { value = "863", label = "Virtual Reality" },
  { value = "864", label = "Vocaloid" },
  { value = "865", label = "Voice Actors" },
  { value = "866", label = "Voyeurism" },
  { value = "867", label = "Waiters" },
  { value = "868", label = "War Records" },
  { value = "869", label = "Wars" },
  { value = "870", label = "Weak Protagonist" },
  { value = "871", label = "Weak to Strong" },
  { value = "872", label = "Wealthy Characters" },
  { value = "873", label = "Werebeasts" },
  { value = "874", label = "Wishes" },
  { value = "875", label = "Witches" },
  { value = "876", label = "Wizards" },
  { value = "877", label = "World Hopping" },
  { value = "1036", label = "World Invasion" },
  { value = "878", label = "World Travel" },
  { value = "879", label = "World Tree" },
  { value = "880", label = "Writers" },
  { value = "1143", label = "Wuxia" },
  { value = "1142", label = "Xianxia" },
  { value = "1141", label = "Xuanhuan" },
  { value = "881", label = "Yandere" },
  { value = "882", label = "Youkai" },
  { value = "883", label = "Younger Brothers" },
  { value = "884", label = "Younger Love Interests" },
  { value = "885", label = "Younger Sisters" },
  { value = "886", label = "Zombies" },
}

function getFilterList()
  return {
    {
      type         = "select",
      key          = "sort",
      label        = "Sort Results By",
      defaultValue = "ratings",
      options = {
        { value = "chapters",    label = "Chapters"            },
        { value = "frequency",   label = "Chapters per Week"   },
        { value = "dateadded",   label = "Date Added"          },
        { value = "favorites",   label = "Favorites"           },
        { value = "lastchpdate", label = "Last Updated"        },
        { value = "numofrate",   label = "Number of Ratings"   },
        { value = "pages",       label = "Pages"               },
        { value = "pageviews",   label = "Pageviews"           },
        { value = "ratings",     label = "Ratings"             },
        { value = "readers",     label = "Readers"             },
        { value = "reviews",     label = "Reviews"             },
        { value = "totalwords",  label = "Total Words"         },
      }
    },
    {
      type         = "select",
      key          = "order",
      label        = "Order By",
      defaultValue = "desc",
      options = {
        { value = "desc", label = "Descending" },
        { value = "asc",  label = "Ascending"  },
      }
    },
    {
      type         = "select",
      key          = "storyStatus",
      label        = "Story Status",
      defaultValue = "all",
      options = {
        { value = "all",       label = "All"       },
        { value = "completed", label = "Completed" },
        { value = "ongoing",   label = "Ongoing"   },
        { value = "hiatus",    label = "Hiatus"    },
      }
    },
    {
      type         = "select",
      key          = "genre_operator",
      label        = "Genres (And/Or)",
      defaultValue = "and",
      options = {
        { value = "and", label = "And" },
        { value = "or",  label = "Or"  },
      }
    },
    {
      type  = "tristate",
      key   = "genres",
      label = "Genres",
      options = {
        { value = "9",    label = "Action"        },
        { value = "902",  label = "Adult"         },
        { value = "8",    label = "Adventure"     },
        { value = "891",  label = "Boys Love"     },
        { value = "7",    label = "Comedy"        },
        { value = "903",  label = "Drama"         },
        { value = "904",  label = "Ecchi"         },
        { value = "38",   label = "Fanfiction"    },
        { value = "19",   label = "Fantasy"       },
        { value = "905",  label = "Gender Bender" },
        { value = "892",  label = "Girls Love"    },
        { value = "1015", label = "Harem"         },
        { value = "21",   label = "Historical"    },
        { value = "22",   label = "Horror"        },
        { value = "37",   label = "Isekai"        },
        { value = "906",  label = "Josei"         },
        { value = "1180", label = "LitRPG"        },
        { value = "907",  label = "Martial Arts"  },
        { value = "20",   label = "Mature"        },
        { value = "908",  label = "Mecha"         },
        { value = "909",  label = "Mystery"       },
        { value = "910",  label = "Psychological" },
        { value = "6",    label = "Romance"       },
        { value = "911",  label = "School Life"   },
        { value = "912",  label = "Sci-fi"        },
        { value = "913",  label = "Seinen"        },
        { value = "914",  label = "Slice of Life" },
        { value = "915",  label = "Smut"          },
        { value = "916",  label = "Sports"        },
        { value = "5",    label = "Supernatural"  },
        { value = "901",  label = "Tragedy"       },
      }
    },
    {
      type         = "select",
      key          = "content_warning_operator",
      label        = "Mature Content (And/Or)",
      defaultValue = "and",
      options = {
        { value = "and", label = "And" },
        { value = "or",  label = "Or"  },
      }
    },
    {
      type  = "tristate",
      key   = "content_warning",
      label = "Mature Content",
      options = {
        { value = "48", label = "Gore"             },
        { value = "50", label = "Sexual Content"   },
        { value = "49", label = "Strong Language"  },
      }
    },
    -- Numeric filters use the site's real compressed parameter names
    -- (mnc/mxc, mnrpw/mxrpw, mnrt/mxrt) — not the long HTML input names.
    {
      type         = "text",
      key          = "min_chapters",
      label        = "Minimum Chapters",
      defaultValue = "",
    },
    {
      type         = "text",
      key          = "max_chapters",
      label        = "Maximum Chapters",
      defaultValue = "",
    },
    {
      type         = "text",
      key          = "min_releases_perweek",
      label        = "Minimum Chapters per Week",
      defaultValue = "",
    },
    {
      type         = "text",
      key          = "max_releases_perweek",
      label        = "Maximum Chapters per Week",
      defaultValue = "",
    },
    {
      -- mxrt is confirmed in a real search; mnrt is inferred from the same
      -- mn/mx naming pattern.
      type         = "text",
      key          = "min_ratings",
      label        = "Minimum Rating (0-5)",
      defaultValue = "",
    },
    {
      type         = "text",
      key          = "max_ratings",
      label        = "Maximum Rating (0-5)",
      defaultValue = "",
    },
    -- tgi/tge: real tag IDs; custom text cannot become a numeric ID, so
    -- only values from the real list are allowed.
    {
      type        = "tag_input",
      key         = "tags_include",
      label       = "Tags (Include)",
      options     = ALL_TAGS,
      allowCustom = false,
    },
    {
      type        = "tag_input",
      key         = "tags_exclude",
      label       = "Tags (Exclude)",
      options     = ALL_TAGS,
      allowCustom = false,
    },
  }
end

-- ── Catalog with filters ──────────────────────────────────────────────────────

function getCatalogFiltered(index, filters)
  local page    = LIB("catalog").nextIndex(index)
  local sort    = filters["sort"]          or "ratings"
  local order   = filters["order"]         or "desc"
  local status  = filters["storyStatus"]   or "all"
  local gmgi    = filters["genre_operator"]         or "and"
  local cmct    = filters["content_warning_operator"] or "and"

  local gi = filters["genres_included"]          or {}
  local ge = filters["genres_excluded"]          or {}
  local ci = filters["content_warning_included"] or {}
  local ce = filters["content_warning_excluded"] or {}

  local url = baseUrl .. "series-finder/?sf=1"
              .. "&sort=" .. sort
              .. "&order=" .. order
              .. "&cp=" .. status
              .. "&pg=" .. tostring(page)

  -- Search text (search_filters = true). It arrives as a one-element list
  -- and is the same sh parameter as getCatalogSearch.
  local query = filters["_query"]
  if type(query) == "table" then query = query[1] end
  query = string_trim(tostring(query or ""))
  if query ~= "" then url = url .. "&sh=" .. url_encode(query) end

  if #gi > 0 then
    url = url .. "&gi=" .. table.concat(gi, ",")
    url = url .. "&mgi=" .. gmgi
  end
  if #ge > 0 then
    url = url .. "&ge=" .. table.concat(ge, ",")
    if #gi == 0 then url = url .. "&mgi=" .. gmgi end
  end
  if #ci > 0 then
    url = url .. "&cti=" .. table.concat(ci, ",")
    url = url .. "&mct=" .. cmct
  end
  if #ce > 0 then
    url = url .. "&cte=" .. table.concat(ce, ",")
    if #ci == 0 then url = url .. "&mct=" .. cmct end
  end

  -- Real numeric parameter names from a search submitted by the site.
  local minChapters = filters["min_chapters"] or ""
  if minChapters ~= "" then url = url .. "&mnc=" .. url_encode(minChapters) end
  local maxChapters = filters["max_chapters"] or ""
  if maxChapters ~= "" then url = url .. "&mxc=" .. url_encode(maxChapters) end
  local minReleases = filters["min_releases_perweek"] or ""
  if minReleases ~= "" then url = url .. "&mnrpw=" .. url_encode(minReleases) end
  local maxReleases = filters["max_releases_perweek"] or ""
  if maxReleases ~= "" then url = url .. "&mxrpw=" .. url_encode(maxReleases) end
  local minRatings = filters["min_ratings"] or ""
  if minRatings ~= "" then url = url .. "&mnrt=" .. url_encode(minRatings) end
  local maxRatings = filters["max_ratings"] or ""
  if maxRatings ~= "" then url = url .. "&mxrt=" .. url_encode(maxRatings) end

  -- tgi/tge/mtgi: same AND/OR pattern as genre/warning, but tag_input only
  -- provides "_included", so include and exclude use separate filters.
  local tgInc = filters["tags_include_included"] or {}
  local tgExc = filters["tags_exclude_included"] or {}
  if #tgInc > 0 then
    url = url .. "&tgi=" .. table.concat(tgInc, ",") .. "&mtgi=or"
  end
  if #tgExc > 0 then
    url = url .. "&tge=" .. table.concat(tgExc, ",")
    if #tgInc == 0 then url = url .. "&mtgi=or" end
  end

  local r = http_get(url)
  if not r.success then return { items = {}, hasNext = false } end

  local items = parseCatalogCards(r.body)
  return { items = items, hasNext = LIB("catalog").hasNextPage(items) }
end
