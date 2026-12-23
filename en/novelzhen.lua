-- ============================================================================
-- Novelzhen - MiruTime plugin (content type: novel)
-- https://novelzhen.com  -  AI-translated Asian web novels + English originals
--
-- Runtime: LuaJ 3.0.1 (Lua 5.2 syntax). There is no // operator, no bitwise
-- operators and no utf8 library; use table.unpack (no global unpack).
-- Keep this file ASCII-only.
--
-- Endpoints used (all observed in recorded browser traffic of the site):
--   catalog/search  GET  /api/searchnovels?page=N&sort=..&order=..&query=..
--                        20 rows per page, page is 1-based
--   novel details   POST /api/fetchsinglenovel  {"slug": "..."}
--   novel tags      POST /api/tags/novels       {"novel_slug": "..."}
--   chapter list    GET  /api/fetchchaptersall?novelId=ID   (whole list, oldest first)
--   chapter text    GET  /novel/<novel-slug>/<chapter-slug>
--                        server-rendered HTML, text inside div.chapter-content
-- ============================================================================

id = "novelzhen"
name = "Novelzhen"
version = "1.0.0"
baseUrl = "https://novelzhen.com/"
language = "en"
icon = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/novelzhen.png"
search_filters = true
referer = "https://novelzhen.com/"

-- ----------------------------------------------------------------------------
-- Shared libraries
-- ----------------------------------------------------------------------------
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

-- ----------------------------------------------------------------------------
-- Constants
-- ----------------------------------------------------------------------------
local PAGE_SIZE = 20          -- rows per page returned by /api/searchnovels
local NOVEL_TTL = 60          -- seconds a fetched novel stays cached
local MAX_CACHED_NOVELS = 24  -- keeps the cache bounded
local DEFAULT_SORT = "views-week"

-- Accepted values for each filter (anything else is ignored, never sent).
local VALID_SORTS = {
  ["views-week"] = true, ["views-all"] = true, ["last_updated"] = true,
  ["created_at"] = true, ["rating"] = true, ["bookmark"] = true,
  ["chapters"] = true, ["name"] = true,
}
local VALID_STATUS = { Ongoing = true, Completed = true, Hiatus = true, Dropped = true }
local VALID_SOURCE = { ai = true, original = true }
local VALID_RELEASE = { released = true, voting = true }
local VALID_AGE = { week = true, month = true, ["3months"] = true, ["6months"] = true, year = true }
local VALID_RATING = { ["3.0"] = true, ["3.5"] = true, ["4.0"] = true, ["4.5"] = true }
local VALID_REVIEWS = { ["5"] = true, ["10"] = true, ["25"] = true, ["50"] = true, ["100"] = true }
local VALID_CHAPTER_VALUES = {
  ["1"] = true, ["10"] = true, ["50"] = true, ["100"] = true,
  ["200"] = true, ["500"] = true, ["1000"] = true,
}

-- Genres the site itself offers in its filter panel (English names only; the
-- API accepts any of its 400+ genre names, these are the ones with 15+ novels).
local GENRES = {
  "Action", "Adult", "Adventure", "Alternate History", "Apocalypse", "Business",
  "Business Management", "Comedy", "Coming of Age", "Contemporary", "Crime", "Cultivation",
  "Dark Fantasy", "Drama", "Dystopian", "Eastern", "Ecchi", "Entertainment",
  "Entertainment Industry", "Face-Slapping", "Family", "Fan Fiction", "Fanfiction", "Fantasy",
  "Game", "Game Elements", "Gender Bender", "Harem", "Historical", "Horror", "Isekai", "Josei",
  "Kingdom Building", "Litrpg", "Magic", "Martial Arts", "Mature", "Mecha", "Medical",
  "Military", "Modern", "Modern Day", "Modern World", "Mystery", "Mythology", "Political",
  "Political Intrigue", "Psychological", "Rebirth", "Reincarnation", "Revenge", "Romance",
  "School", "School Life", "Sci-Fi", "Science Fiction", "Seinen", "Shoujo", "Shounen",
  "Shounen Ai", "Showbiz", "Slice of Life", "Smut", "Sports", "Strategy", "Supernatural",
  "Survival", "Suspense", "System", "Thriller", "Time Travel", "Tragedy", "Transmigration",
  "Urban", "Urban Fantasy", "Video games", "War", "Wuxia", "Xianxia", "Xuanhuan", "Yaoi",
  "Yuri",
}

-- The 500 most used tags, as suggestions for the tag filters. The tag filters
-- also accept any text typed by the user (the site knows ~6800 tags).
local POPULAR_TAGS = {
  "Weak to Strong", "System", "Revenge", "Demons", "Strong Protagonist", "Cultivation",
  "Male Lead", "Magic", "Immortals", "Overpowered MC", "Gods", "Schemes And Conspiracies",
  "Male", "Proactive", "Hidden Identity", "Martial Arts", "Survival", "Secrets",
  "Hiding True Abilities", "Clever", "Pragmatic", "Determined", "Coming of Age",
  "Underestimated", "Transported to Another World", "Transmigration", "Cheat Skill", "Clans",
  "Reincarnation", "Secretive", "Monsters", "Fantasy World", "Special Abilities", "Slow Burn",
  "Multiple Realms", "Past Plays a Big Role", "Imperial Court", "Spirits", "Beasts",
  "Mysterious Past", "Calm", "Sects", "Ancient China", "Military", "Overpowered",
  "Parallel World", "Protagonist Strong from the Start", "Modern World", "Warrior",
  "Mystery Solving", "Sword Wielder", "Nobles", "Guilds", "Qi", "Bandits", "Scholar",
  "Game Elements", "Harem", "Internal Energy", "Male Protagonist", "Kingdom Building",
  "Tragic Past", "Modern Setting", "Beautiful Female Lead", "Wuxia World", "Female Lead",
  "Divine Power", "Student", "Gangs", "Apocalypse", "Handsome Male Lead", "Assassin",
  "Teamwork", "Merchant", "Bloodline", "World Hopping", "World Travel", "Ruthless",
  "Anti-Hero", "Cultivator", "General", "Villain Protagonist", "Calm Protagonist",
  "Misunderstandings", "Clever Protagonist", "Strategist", "Romantic Subplot", "Modern Day",
  "Hard-Working Protagonist", "Time Travel", "Second Chance", "Amnesia",
  "Overpowered Protagonist", "Ruthless Protagonist", "Female Protagonist", "Dragons",
  "Sword and Magic", "Female", "Face Slapping", "Cunning Protagonist", "Royalty",
  "Strong Love Interests", "Love Interest Falls in Love First", "Character Growth", "Doctor",
  "Virtual Reality", "Academy", "School Life", "Determined Protagonist", "Polygamy",
  "Level System", "Genius Protagonist", "Devoted Love Interests", "Aristocracy", "Wars",
  "Betrayal", "Elves", "Soldier", "Alchemy", "Underestimated Protagonist",
  "Strong to Stronger", "Politics", "Time Skip", "Dense Protagonist", "Family", "Antihero",
  "Evolution", "Multiple POV", "Slow Romance", "Artifacts", "Beast Companions", "Humans",
  "Comedy", "Survivor", "Cheats", "Farmer", "Disciple", "Fast Paced", "Modern Knowledge",
  "Urban Setting", "Chef", "Martial Artist", "Assassins", "Hunter", "Antihero Protagonist",
  "Arrogant Characters", "Shameless Protagonist", "Bloodlines", "Kingdoms",
  "Confident Protagonist", "Loyal Subordinates", "R-18", "Fast Cultivation",
  "Hiding True Identity", "Strength-based Social Hierarchy", "Adapted to Manhua",
  "Body Tempering", "Dungeons", "Ghosts", "Leader", "Alchemist", "Knights",
  "Older Love Interests", "Cold Protagonist", "System Administrator", "Depictions of Cruelty",
  "Possessive Characters", "Pregnancy", "Aliens", "Poor to Rich", "Doting Love Interests",
  "Marriage", "Power Couple", "Soldiers", "Adapted to Manhwa", "Friendship",
  "Lucky Protagonist", "Noble", "Celebrities", "European Ambience", "Rape",
  "Caring Protagonist", "Comedic Undertone", "action", "Demon Lord", "Post-Apocalyptic",
  "Romance", "Wealthy Characters", "Adapted to Manga", "Cautious Protagonist",
  "First-time Interc**rse", "Hidden Abilities", "Entrepreneur", "Famous Protagonist",
  "Mercenary", "Underdog Story", "Unique Cultivation Technique", "Alternate World",
  "Arranged Marriage", "Dwarfs", "Naive Protagonist", "Transmigrator",
  "Charismatic Protagonist", "Prison", "Death of Loved Ones", "Entertainment Industry",
  "Teacher", "Dark", "Researcher", "Actor", "Average-looking Protagonist", "Fisherman",
  "Government", "Late Romance", "Vampires", "Engineer", "Healer", "Heroes",
  "Manipulative Characters", "Mythical Beasts", "Zombies", "Adventurers",
  "Cold Love Interests", "Evil Gods", "Fast Learner", "Magic Beasts", "Martial Artists",
  "Reincarnated in Another World", "Soul Power", "Adventure", "Army Building", "Death",
  "Doctors", "Elemental Magic", "Mature Protagonist", "Mystery", "Wizards", "Adventurer",
  "Demi-Humans", "Fantasy Creatures", "R-15", "Schools", "Loli", "Pets", "Rebirth", "Tsundere",
  "Yandere", "Artificial Intelligence", "Blacksmith", "Corporations", "Familial Love",
  "Obsessive Love", "Secret Organizations", "Strategic", "Strategic Battles", "Magical Space",
  "Political Intrigue", "Racism", "Resource Management", "S*aves", "Beastkin", "Commander",
  "Family Conflict", "Human-Nonhuman Relationship", "Necromancer", "Pragmatic Protagonist",
  "Charming Protagonist", "Goddesses", "Gore", "Male Yandere", "Master-Disciple Relationship",
  "Mysterious Family Background", "None", "Power Struggle", "Proactive Protagonist",
  "Scientist", "Angels", "Charismatic", "Cruel Characters", "Investor", "Mercenaries",
  "Money Grubber", "Multiple Transported Individuals", "Previous Life Talent", "Tactician",
  "Urban Fantasy", "Villainess Noble Girls", "Age Progression", "Business Management",
  "Carefree Protagonist", "Complex Family Relationships", "Cultivators", "Gamers", "Heir",
  "Official", "Sudden Strength Gain", "Businessman", "Poor Protagonist", "Reincarnated", "Spy",
  "Survivalist", "Factions", "Godly Powers", "School", "Showbiz",
  "Appearance Different from Actual Age", "Crafting", "Enemies Become Lovers", "Hardworking",
  "Interdimensional Travel", "Office Worker", "Police", "Ruler", "Smart Couple",
  "Accelerated Growth", "Cute Protagonist", "Emperor", "Firearms", "Generals", "Leadership",
  "Mage", "Nationalism", "Parody", "Pill Concocting", "Religions", "Students", "Bureaucracy",
  "Evil Protagonist", "Future Knowledge", "Historical China", "Lazy Protagonist",
  "Magic Formations", "Prince", "Saints", "Time Manipulation", "Acting", "Appearance Changes",
  "Black Belly", "Daily Life", "Genius", "Goblins", "Inheritance", "Lack of Common Sense",
  "Master-Servant Relationship", "Medical Knowledge", "Ninja", "Orphans",
  "Perverted Protagonist", "Quirky Characters", "Secret Identity", "Skill Assimilation",
  "Cook", "Enemies Become Allies", "God Protagonist", "Grinding", "Humanoid Protagonist",
  "Hunters", "Investigator", "Laborer", "Merchants", "Multiple Identities", "Past Trauma",
  "Pirates", "Rape Victim Becomes Lover", "Technology", "Unreliable Narrator", "War",
  "Younger Love Interests", "Childcare", "Childhood Friends", "Cooking", "Gamer",
  "Game Ranking System", "Loner Protagonist", "MMORPG", "Scavenger",
  "Transported into a Game World", "Alternate History", "Chakra", "Cute Children", "Detective",
  "Director", "Discrimination", "Early Romance", "Guardian", "Long Separations",
  "Martial Soul", "Multiple Reincarnated Individuals", "Officials", "Survival Game",
  "Ancient Times", "Clingy Lover", "Couple Growth", "Fanfiction", "Hated Protagonist",
  "Kind Love Interests", "Maids", "Orcs", "Popular Love Interests", "Sharp-tongued Characters",
  "Souls", "Spear Wielder", "Actors", "Bodyguard", "Heavenly Tribulation", "Hierarchy", "Lord",
  "Magical Technology", "Mutated Creatures", "Personality Changes", "Priests", "Producer",
  "Servants", "Summoning", "Unconditional Love", "Adapted to Anime", "Artifact Crafting",
  "Broken Engagement", "Contracts", "Criminals", "Curses", "Empires", "Families", "Fans",
  "Futuristic Setting", "Manipulative", "Media", "Swordsman", "Writer", "Administrator",
  "Age Regression", "CEO", "Contemporary China", "Doting Older Siblings", "Eye Powers",
  "Harsh Training", "Herbalist", "Human Experimentation", "Inventor", "Jack of All Trades",
  "Manager", "Phoenixes", "Slaves", "Unlucky Protagonist", "Urban", "Worker",
  "Abusive Characters", "Apathetic Protagonist", "Apprentice", "Battle Academy", "Bullying",
  "Confident", "Directors", "Eidetic Memory", "Fairies", "Family Dynamics",
  "Gate to Another World", "Heartwarming", "Hierarchical Society", "Mob Protagonist",
  "Ninjutsu", "Persistent Love Interests", "Police Officer", "Rebels", "Strong from the Start",
  "Summoner", "Summoning Magic", "Werebeasts", "Alternate Reality", "Army",
  "Child Protagonist", "Historical Fiction", "Historical Figures", "Identity Crisis",
  "Monster Tamer", "Resourceful", "Scout", "Transformation Ability", "Adapted to Drama",
  "Archery", "Base Building", "Comedy of Errors", "Doting Parents", "Empire",
  "Evil Organizations", "Farming", "Game World", "Handsome", "Jealousy",
  "Near-Death Experience", "Ninjas", "Orphan", "Outer Space", "Poisons", "Politician",
  "Programmer", "Scheming", "Screenwriter", "Sect Leader", "Siblings",
}

-- ----------------------------------------------------------------------------
-- Small helpers
-- ----------------------------------------------------------------------------
local function origin()
  local b = baseUrl
  if type(b) ~= "string" or b == "" then b = "https://novelzhen.com" end
  local o = LIB("urls").origin(b)
  if not o then return "" end
  return (o:gsub("/+$", ""))
end

local function trim(s)
  if s == nil then return "" end
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The host hands single values as strings and multi values as arrays; some
-- keys (like sort_ascending) arrive as arrays too. Accept both shapes.
local function one(v)
  if type(v) == "table" then v = v[1] end
  if v == nil then return nil end
  v = trim(v)
  if v == "" then return nil end
  return v
end

local function many(v)
  local out = {}
  if type(v) == "table" then
    for i = 1, #v do
      local s = trim(v[i])
      if s ~= "" then out[#out + 1] = s end
    end
  elseif v ~= nil then
    local s = trim(v)
    if s ~= "" then out[1] = s end
  end
  return out
end

local function options_from(list)
  local out = {}
  for i = 1, #list do out[i] = { value = list[i], label = list[i] } end
  return out
end

-- Integer-valued numbers print without ".0"; returns nil for non numbers.
local function fmt_int(v)
  local n = tonumber(v)
  if not n then return nil end
  return string.format("%d", n)
end

-- One decimal built with integer math. LuaJ's string.format ignores the
-- precision of %f ("%.1f" of 4.37 gives "4.37"), standard Lua rounds it.
local function fmt_rating(r)
  local tenths = math.floor(r * 10 + 0.5)
  return string.format("%d.%d", math.floor(tenths / 10), tenths % 10)
end

-- 825128 -> "825,128"
local function thousands(v)
  local s = fmt_int(v)
  if not s then return nil end
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  out = out:gsub("^,", "")
  return out
end

-- Minimal JSON string escape (slugs are plain ASCII, this is just a guard).
local function json_str(s)
  local esc = tostring(s):gsub('[%c"\\]', function(c)
    return string.format("\\u%04x", c:byte())
  end)
  return '"' .. esc .. '"'
end

-- ----------------------------------------------------------------------------
-- Dates: the API returns ISO-8601 UTC ("2026-12-09T13:36:00.751Z").
-- The host wants `uploaded` as a Lua number of epoch milliseconds.
-- ----------------------------------------------------------------------------
local function days_from_civil(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function iso_to_ms(s)
  if type(s) ~= "string" then return nil end
  local y, mo, d, h, mi, sec, frac =
    s:match("^(%d%d%d%d)-(%d%d)-(%d%d)[T ](%d%d):(%d%d):(%d%d)%.?(%d*)")
  if not y then return nil end
  local ms = 0
  if frac and frac ~= "" then ms = tonumber((frac .. "00"):sub(1, 3)) or 0 end
  local days = days_from_civil(tonumber(y), tonumber(mo), tonumber(d))
  return (((days * 24 + tonumber(h)) * 60 + tonumber(mi)) * 60 + tonumber(sec)) * 1000 + ms
end

-- ----------------------------------------------------------------------------
-- HTTP (all endpoints answer JSON)
-- ----------------------------------------------------------------------------
local function api_headers(ref)
  return {
    ["Accept"] = "application/json, text/plain, */*",
    ["Referer"] = origin() .. (ref or "/search"),
  }
end

-- Returns decoded JSON, or nil plus an error message.
local function api_get(path, ref)
  local r = http_get(origin() .. path, { headers = api_headers(ref) })
  if not r or not r.success then
    return nil, "request failed (" .. tostring(r and r.code or "no response") .. ") " .. path
  end
  local data = json_parse(r.body or "")
  if data == nil then return nil, "unexpected response from " .. path end
  return data
end

local function api_post(path, json_body, ref)
  local h = api_headers(ref)
  h["Content-Type"] = "application/json"
  h["Origin"] = origin()
  local r = http_post(origin() .. path, json_body, { headers = h })
  if not r or not r.success then
    return nil, "request failed (" .. tostring(r and r.code or "no response") .. ") " .. path
  end
  local data = json_parse(r.body or "")
  if data == nil then return nil, "unexpected response from " .. path end
  return data
end

-- ----------------------------------------------------------------------------
-- Novel cache. The host reads a book field by field (title, cover, description,
-- genres, ...) and only GET requests are memoized by the host, so the POST that
-- returns the novel is cached here to avoid ~9 identical requests per book.
-- ----------------------------------------------------------------------------
local novelCache = {}
local novelCacheSize = 0

local function slug_of(url)
  if type(url) ~= "string" then return nil end
  local s = url:match("/novel/([^/%?#]+)")
  if s and s ~= "" then return s end
  return nil
end

-- Fetches the novel record directly (no cache read or write).
local function fetch_novel(url)
  local slug = slug_of(url)
  if not slug then return nil, "not a Novelzhen novel URL: " .. tostring(url) end
  local data, err = api_post("/api/fetchsinglenovel", '{"slug":' .. json_str(slug) .. '}',
    "/novel/" .. slug)
  if not data then return nil, err end
  if type(data) ~= "table" or data.id == nil then return nil, "novel not found: " .. slug end
  return { at = os.time(), slug = slug, data = data }
end

-- Returns a cache entry { at, slug, data, tags } or nil plus an error message.
local function load_novel(url, fresh)
  local slug = slug_of(url)
  if not slug then return nil, "not a Novelzhen novel URL: " .. tostring(url) end
  local hit = novelCache[slug]
  if hit and not fresh and (os.time() - hit.at) < NOVEL_TTL then return hit end
  local entry, err = fetch_novel(url)
  if not entry then return nil, err end
  if novelCache[slug] == nil then
    if novelCacheSize >= MAX_CACHED_NOVELS then
      novelCache = {}
      novelCacheSize = 0
    end
    novelCacheSize = novelCacheSize + 1
  end
  novelCache[slug] = entry
  return entry
end

local function need_novel(url, fresh)
  local entry, err = load_novel(url, fresh)
  if not entry then error("Novelzhen: " .. tostring(err), 0) end
  return entry
end

-- Tags are optional decoration: any failure just yields an empty list.
local function load_tags(entry)
  if entry.tags ~= nil then return entry.tags end
  local names = {}
  local ok, data = pcall(api_post, "/api/tags/novels",
    '{"novel_slug":' .. json_str(entry.slug) .. '}', "/novel/" .. entry.slug)
  if ok and type(data) == "table" then
    for i = 1, #data do
      local t = data[i]
      if type(t) == "table" and type(t.name) == "string" and t.name ~= "" then
        names[#names + 1] = t.name
      end
    end
  end
  entry.tags = names
  return names
end

-- ----------------------------------------------------------------------------
-- Catalog / search / filters
-- ----------------------------------------------------------------------------
local function to_item(n)
  if type(n) ~= "table" or type(n.slug) ~= "string" or type(n.title) ~= "string" then
    return nil
  end
  local item = {
    title = n.title,
    url = origin() .. "/novel/" .. n.slug,
  }
  if type(n.image) == "string" and n.image ~= "" then item.cover = absUrl(n.image) end
  local rating = tonumber(n.rating)
  if rating and rating > 0 then item.rating = fmt_rating(rating) end
  if type(n.author) == "string" and trim(n.author) ~= "" then item.author = trim(n.author) end
  return item
end

local function add(q, key, value)
  if value ~= nil and value ~= "" then
    q[#q + 1] = key .. "=" .. LIB("catalog").urlEncode(tostring(value))
  end
end

-- p: { query, sort, order, status, source, release, genres[], genre_mode,
--      tags[], tag_mode, exclude_tags[], chapter_op, chapter_value, added,
--      min_rating, min_reviews }
local function run_catalog(index, p)
  local page = LIB("catalog").nextIndex(tonumber(index) or 0)
  if page < 1 then page = 1 end

  local q = {}
  add(q, "page", fmt_int(page))
  add(q, "sort", p.sort or DEFAULT_SORT)
  add(q, "order", p.order or "desc")
  add(q, "query", p.query)
  add(q, "status", p.status)
  add(q, "source", p.source)
  if p.genres and #p.genres > 0 then
    add(q, "include_genres", table.concat(p.genres, ","))
    add(q, "genre_mode", p.genre_mode or "and")
  end
  if p.tags and #p.tags > 0 then
    add(q, "include_tags", table.concat(p.tags, ","))
    add(q, "tag_mode", p.tag_mode or "and")
  end
  if p.exclude_tags and #p.exclude_tags > 0 then
    add(q, "exclude_tags", table.concat(p.exclude_tags, ","))
  end
  add(q, "release_status", p.release)
  if p.chapter_op and p.chapter_value then
    add(q, "chapter_type", "chapter")
    add(q, "chapter_op", p.chapter_op)
    add(q, "chapter_value", p.chapter_value)
  end
  add(q, "addition_age", p.added)
  add(q, "min_rating", p.min_rating)
  add(q, "min_reviews", p.min_reviews)

  local data, err = api_get("/api/searchnovels?" .. table.concat(q, "&"), "/search")
  if not data then error("Novelzhen: " .. tostring(err), 0) end

  local items = {}
  if type(data) == "table" then
    for i = 1, #data do
      local item = to_item(data[i])
      if item then items[#items + 1] = item end
    end
  end

  -- Every row carries total_count (rows matching the whole query).
  local hasNext
  local first = type(data) == "table" and data[1] or nil
  local total = type(first) == "table" and tonumber(first.total_count) or nil
  if total then
    hasNext = (page * PAGE_SIZE) < total
  else
    hasNext = (#items >= PAGE_SIZE)
  end
  return { items = items, hasNext = hasNext }
end

-- Translates the host filter map (see getFilterList) into run_catalog params.
local function read_filters(f)
  local p = {}
  if type(f) ~= "table" then return p end

  p.query = one(f["_query"])

  local sort = one(f["sort"])
  if sort and VALID_SORTS[sort] then p.sort = sort end
  p.order = (one(f["sort_ascending"]) == "true") and "asc" or "desc"

  local status = one(f["status"])
  if status and VALID_STATUS[status] then p.status = status end
  local source = one(f["source"])
  if source and VALID_SOURCE[source] then p.source = source end
  local release = one(f["release"])
  if release and VALID_RELEASE[release] then p.release = release end

  p.genres = many(f["genres_included"])
  p.genre_mode = (one(f["genre_mode"]) == "or") and "or" or "and"
  p.tags = many(f["tags_included"])
  p.tag_mode = (one(f["tag_mode"]) == "or") and "or" or "and"
  p.exclude_tags = many(f["exclude_tags_included"])

  local chapters = one(f["chapters"])
  if chapters then
    local op, value = chapters:match("^(%a+):(%d+)$")
    if (op == "min" or op == "max") and VALID_CHAPTER_VALUES[value] then
      p.chapter_op = op
      p.chapter_value = value
    end
  end

  local added = one(f["added"])
  if added and VALID_AGE[added] then p.added = added end
  local min_rating = one(f["min_rating"])
  if min_rating and VALID_RATING[min_rating] then p.min_rating = min_rating end
  local min_reviews = one(f["min_reviews"])
  if min_reviews and VALID_REVIEWS[min_reviews] then p.min_reviews = min_reviews end
  return p
end

function getCatalogList(index)
  return run_catalog(index, {})
end

function getCatalogSearch(index, query)
  return run_catalog(index, { query = one(query) })
end

function getCatalogFiltered(index, filters)
  return run_catalog(index, read_filters(filters))
end

local function build_filter_list()
  return {
    {
      key = "sort", type = "sort", label = "Sort by", defaultValue = DEFAULT_SORT,
      options = {
        { value = "views-week", label = "Weekly Views" },
        { value = "views-all", label = "Total Views" },
        { value = "last_updated", label = "Last Updated" },
        { value = "created_at", label = "Addition Date" },
        { value = "rating", label = "Rating" },
        { value = "bookmark", label = "Bookmarks" },
        { value = "chapters", label = "Chapter Count" },
        { value = "name", label = "Name" },
      },
    },
    {
      key = "status", type = "select", label = "Status",
      options = {
        { value = "", label = "All" },
        { value = "Ongoing", label = "Ongoing" },
        { value = "Completed", label = "Completed" },
        { value = "Hiatus", label = "Hiatus" },
        { value = "Dropped", label = "Dropped" },
      },
    },
    {
      key = "source", type = "select", label = "Type",
      options = {
        { value = "", label = "All novels" },
        { value = "ai", label = "AI translated" },
        { value = "original", label = "English original" },
      },
    },
    { key = "genres", type = "checkbox", label = "Genres", options = options_from(GENRES) },
    {
      key = "genre_mode", type = "select", label = "Genre match", defaultValue = "and",
      options = {
        { value = "and", label = "All selected genres" },
        { value = "or", label = "Any selected genre" },
      },
    },
    { key = "tags", type = "tag_input", label = "Tags", options = options_from(POPULAR_TAGS) },
    {
      key = "tag_mode", type = "select", label = "Tag match", defaultValue = "and",
      options = {
        { value = "and", label = "All selected tags" },
        { value = "or", label = "Any selected tag" },
      },
    },
    {
      key = "exclude_tags", type = "tag_input", label = "Exclude tags",
      options = options_from(POPULAR_TAGS),
    },
    {
      key = "chapters", type = "select", label = "Chapters",
      options = {
        { value = "", label = "Any" },
        { value = "min:10", label = "10+" },
        { value = "min:50", label = "50+" },
        { value = "min:100", label = "100+" },
        { value = "min:200", label = "200+" },
        { value = "min:500", label = "500+" },
        { value = "min:1000", label = "1000+" },
        { value = "max:50", label = "Up to 50" },
        { value = "max:100", label = "Up to 100" },
        { value = "max:200", label = "Up to 200" },
      },
    },
    {
      key = "added", type = "select", label = "Added",
      options = {
        { value = "", label = "Any time" },
        { value = "week", label = "Last week" },
        { value = "month", label = "Last month" },
        { value = "3months", label = "Last 3 months" },
        { value = "6months", label = "Last 6 months" },
        { value = "year", label = "Last year" },
      },
    },
    {
      key = "min_rating", type = "select", label = "Minimum rating",
      options = {
        { value = "", label = "Any" },
        { value = "3.0", label = "3.0+" },
        { value = "3.5", label = "3.5+" },
        { value = "4.0", label = "4.0+" },
        { value = "4.5", label = "4.5+" },
      },
    },
    {
      key = "min_reviews", type = "select", label = "Minimum reviews",
      options = {
        { value = "", label = "Any" },
        { value = "5", label = "5+" },
        { value = "10", label = "10+" },
        { value = "25", label = "25+" },
        { value = "50", label = "50+" },
        { value = "100", label = "100+" },
      },
    },
    {
      key = "release", type = "select", label = "Release status",
      options = {
        { value = "", label = "All" },
        { value = "released", label = "Released" },
        { value = "voting", label = "On voting" },
      },
    },
  }
end

-- The host calls getFilterList() on every filtered catalog request (to learn
-- which keys are single values), so the schema is built once and reused.
local filterListCache = nil

function getFilterList()
  if filterListCache == nil then filterListCache = build_filter_list() end
  return filterListCache
end

-- ----------------------------------------------------------------------------
-- Book details (one POST, shared by every getter through the cache above)
-- ----------------------------------------------------------------------------
function getBookTitle(url)
  return need_novel(url).data.title
end

function getBookCoverImageUrl(url)
  local image = need_novel(url).data.image
  if type(image) == "string" and image ~= "" then return absUrl(image) end
  return nil
end

function getBookDescription(url)
  local synopsis = need_novel(url).data.synopsis
  if type(synopsis) ~= "string" then return nil end
  synopsis = trim(synopsis)
  if synopsis == "" then return nil end
  return synopsis
end

function getBookGenres(url)
  local genre = need_novel(url).data.genre
  local list = {}
  if type(genre) == "string" then
    for part in genre:gmatch("[^,]+") do
      local g = trim(part)
      if g ~= "" then list[#list + 1] = g end
    end
  end
  return LIB("meta").collectGenres(list)
end

function getBookRating(url)
  local r = tonumber(need_novel(url).data.rating)
  if r and r > 0 then return fmt_rating(r) end
  return nil
end

function getBookStatus(url)
  return LIB("meta").status(need_novel(url).data.status)
end

function getBookLastUpdate(url)
  local n = need_novel(url).data
  return LIB("meta").normalizeDate(n.chapterupdated_at)
    or LIB("meta").normalizeDate(n.updated_at)
end

function getBookAuthor(url)
  local author = need_novel(url).data.author
  if type(author) == "string" and trim(author) ~= "" then return trim(author) end
  return nil
end

function getBookExtras(url)
  local entry = need_novel(url)
  local n = entry.data
  local x = {}

  local alt = n.alt_titles
  if type(alt) == "table" then
    local parts = {}
    for i = 1, #alt do
      if type(alt[i]) == "string" and trim(alt[i]) ~= "" then parts[#parts + 1] = trim(alt[i]) end
    end
    if #parts > 0 then x["Alternative titles"] = table.concat(parts, "; ") end
  elseif type(alt) == "string" and trim(alt) ~= "" then
    x["Alternative titles"] = trim(alt)
  end

  if type(n.chinese_title) == "string" and trim(n.chinese_title) ~= "" then
    x["Chinese title"] = trim(n.chinese_title)
  end
  if type(n.translator) == "string" and n.translator ~= "" then x["Translator"] = n.translator end
  if type(n.origin_language) == "string" and n.origin_language ~= "" then
    x["Original language"] = n.origin_language
  end

  local chapters = fmt_int(n.chapter_count)
  if chapters then x["Chapters"] = chapters end
  local words = thousands(n.totalwordcount)
  if words then x["Words"] = words end
  local views = thousands(n.viewsalltime)
  if views then x["Views"] = views end
  local bookmarks = tonumber(n.bookmark_count)
  if bookmarks and bookmarks > 0 then x["Bookmarks"] = fmt_int(bookmarks) end
  local reviews = tonumber(n.review_count)
  if reviews and reviews > 0 then x["Reviews"] = fmt_int(reviews) end
  if type(n.release_status) == "string" and n.release_status ~= "" then
    x["Release status"] = n.release_status
  end

  local tags = load_tags(entry)
  if #tags > 0 then x["Tags"] = table.concat(tags, ", ") end
  return x
end

-- ----------------------------------------------------------------------------
-- Chapters
-- ----------------------------------------------------------------------------
function getChapterList(url)
  local entry = need_novel(url)
  local id = fmt_int(entry.data.id) or tostring(entry.data.id)
  local list, err = api_get("/api/fetchchaptersall?novelId=" .. LIB("catalog").urlEncode(id),
    "/novel/" .. entry.slug)
  if not list then error("Novelzhen: " .. tostring(err), 0) end
  if type(list) ~= "table" then error("Novelzhen: unexpected chapter list", 0) end

  -- The API already answers oldest first; flip it if that ever changes
  -- (the host expects chapter 1 first and never reorders).
  local reverse = false
  if #list > 1 then
    local a, b = tonumber(list[1].index), tonumber(list[#list].index)
    if a and b and a > b then reverse = true end
  end

  local base = origin() .. "/novel/" .. entry.slug .. "/"
  local out = {}
  for i = 1, #list do
    local c = list[reverse and (#list - i + 1) or i]
    if type(c) == "table" and type(c.slug) == "string" and c.slug ~= "" then
      local title = c.title
      if type(title) ~= "string" or trim(title) == "" then
        title = "Chapter " .. (fmt_int(c.index) or tostring(#out + 1))
      end
      local chapter = { title = trim(title), url = base .. c.slug }
      local uploaded = iso_to_ms(c.updated_at)
      if uploaded then chapter.uploaded = uploaded end
      out[#out + 1] = chapter
    end
  end
  return out
end

-- Cheap change detection: the novel record carries the chapter count and the
-- time of the last chapter update, so no 100+ KB chapter list is needed.
function getChapterListHash(url)
  local entry = fetch_novel(url)
  if not entry then return nil end
  local n = entry.data
  return (fmt_int(n.chapter_count) or "0") .. "|"
    .. tostring(n.chapterupdated_at or n.updated_at or "")
end

-- The host downloads the chapter page and passes its HTML here. Paragraphs are
-- plain <p> tags inside div.chapter-content; html_text() joins them with a
-- blank line, which the reader splits back into paragraphs.
function getChapterText(html, url)
  local node = html_select_first(html, ".chapter-content")
  local text = ""
  if node then text = trim(html_text(node) or "") end
  if text == "" then
    show_error("Novelzhen",
      "The chapter text was not found. The chapter may be locked or empty, or the site layout changed.")
    return nil
  end
  return text
end
