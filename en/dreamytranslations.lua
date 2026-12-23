-- ============================================================================
--  Dreamy Translations  ·  https://dreamy-translations.com
--  Web novels translated into English (Korean, Japanese and Chinese originals), read as text.
--
--  Site map (a Next.js site behind Cloudflare; the data of every page travels inside the page as
--  <script>self.__next_f.push([1,"..."])</script> chunks):
--    /series                    the whole library in ONE page: every novel with its views, chapter
--                               count, genres, tags and dates. The page's own search box, filters and
--                               sorting run in the browser over that list, so this plugin does the
--                               same over a copy of it and hands the result over 15 novels at a time.
--    /novel/<slug>              book page: synopsis, genres, tags and the index of every chapter
--    /novel/<slug>/chapter/<n>  chapter page; the text is a run of <p class="line"> inside
--                               <article class="chapter-content">
--
--  Illustrations: some chapters end with a picture (a "#Caption" line and an image) that the site
--  publishes ahead of the text. They are left out on purpose; only the story text is read.
--
--  Premium chapters: the book page indexes them, but the site only hands their text to accounts that
--  unlocked them, so the chapter list holds the free chapters only.
-- ============================================================================

-- v1.0.0: first version, written from captures of the site (library, page of a
--   168-chapter novel and one chapter).
--   * Catalog: the site does not paginate the library; it sends it whole in one page (/series). The
--     plugin keeps a copy and hands it over 15 at a time (the copy is read again when opening the
--     list if it is older than a minute, and reused for up to 15 minutes while scrolling).
--   * Sort and filters like the site's: views, update, added date, chapters and title
--     (ascending or descending), status, genres (with excluded), tags, author and chapter range.
--     The search looks at title, short synopsis, genres and tags.
--   * Book page: title, cover, full synopsis, genres and tags, author, status, chapters and views.
--   * Chapter list: only the free ones ("Chapter N: Title"); premium ones cannot be read without
--     an account and are left out. The "(Illustration)" marker is removed from the title.
--   * Text: the <p class="line"> of the chapter; without the image or its caption "#Name"
--     (illustrations), without lines that advertise the site and with scene breaks as "* * *".

-- ── Metadata ─────────────────────────────────────────────────────────────────
id           = "dreamytranslations"
name         = "Dreamy Translations"
version      = "1.0.0"
baseUrl      = "https://dreamy-translations.com"
language     = "en"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/dreamytranslations.png"

-- The text typed in the search box can travel together with the filters:
-- getCatalogFiltered receives it under the reserved "_query" key.
search_filters = true

-- Covers live on a storage host of the site; the browser sends the site itself as Referer.
referer = (baseUrl:gsub("/+$", "")) .. "/"

-- ── Site data ────────────────────────────────────────────────────────────────

local SITE = "Dreamy Translations"

-- The site loads its library 15 novels at a time while the page is scrolled.
local PAGE_SIZE = 15

-- The library is one page of ~350 KB, and the app asks for the lists with its caches bypassed, so a
-- copy is kept here. The first page of a list reads it again when the copy is older than SNAP_FRESH_MS;
-- the following pages (scrolling down) reuse it for up to SNAP_KEEP_MS so they all come from one copy.
local SNAP_FRESH_MS = 60 * 1000
local SNAP_KEEP_MS  = 15 * 60 * 1000

-- Sort values: "<field>_<direction>". "relevance" only makes sense together with a text.
local SORTS = {
    { "views_desc",    "Most viewed" },
    { "updated_desc",  "Recently updated" },
    { "created_desc",  "Newest added" },
    { "chapters_desc", "Most chapters" },
    { "title_asc",     "Title A-Z" },
    { "views_asc",     "Least viewed" },
    { "updated_asc",   "Least recently updated" },
    { "created_asc",   "Oldest added" },
    { "chapters_asc",  "Fewest chapters" },
    { "title_desc",    "Title Z-A" },
    { "relevance",     "Best match (needs search text)" },
}

-- What the plugin opens with (Settings -> "Default list"). Values are sort values.
local HOME_KEY = "dreamytranslations_home"
local HOME_CHOICES = {
    { "views_desc",    "Most viewed" },
    { "updated_desc",  "Recently updated" },
    { "created_desc",  "Newest added" },
    { "chapters_desc", "Most chapters" },
    { "title_asc",     "Title A-Z" },
}

-- Fallback lists for the filter panel, taken from the site's series page when this plugin was
-- written. Once the series list has been read, the panel uses the genres and tags it really holds.
local STATIC_GENRES = {
    "Academy", "Action", "Adult", "Adventure", "Alternate History", "Apocalypse",
    "Comedy", "Cultivation", "Dark", "Drama", "Eastern Fantasy", "Ecchi",
    "Fantasy", "Game", "Gender Bender", "Harem", "Historical", "Horror",
    "Isekai", "Martial Arts", "Mature", "Medical", "Military", "Modern Life",
    "Mystery", "Political", "Psychological", "Regression", "Reincarnation", "Revenge",
    "Rofan", "Romance", "School Life", "Sci-Fi", "Seinen", "Slice of Life",
    "Smut", "Supernatural", "Survival", "Thriller", "Transmigration", "Urban Fantasy",
    "Xianxia",
}

local STATIC_TAGS = {
    "Abandoned Children", "Abusive Family", "Academic Pressure", "Academy",
    "Academy Politics", "Accelerated Growth", "Achievement", "Acting",
    "Adapted to Manhwa", "Adoption", "Adult Game", "Adultery",
    "Adventure", "Adventurers", "Age Gap", "Age Regression",
    "Ahegao", "AI", "Alchemy", "Alien Parasite",
    "Altered Timeline", "Alternate World", "Ambition", "Amnesia",
    "Anal", "Analingus", "Ancestral Power", "Ancient China",
    "Ancient Greece", "Androids", "Animal Companion", "Anti-Hero Protagonist",
    "Aphrodisiac", "Apocalypse", "Appearance Different from Actual Age", "Archaeology",
    "Archmage", "Aristocracy", "Army Building", "Arranged Marriage",
    "Arrays", "Art", "Artifacts", "Artist",
    "Artistic Expression", "Artistic Struggle", "Assassination", "Author",
    "Author Avatar", "Authorial Control", "Avatar", "Avenger",
    "Awakener", "Awakening", "Barbarian", "Barbarians",
    "Battle Royale", "BDSM", "Beast Taming", "Beastification",
    "Beastkin", "Beautiful Female Lead", "Betrayal", "Black Flames",
    "Black Magic", "Blackmail", "Blacksmith", "Blood Manipulation",
    "Body Horror", "Body Modification", "Body Swap", "Bodyguard",
    "Bondage", "Boss-Subordinate Relationship", "Boyfriend-Girlfriend Relationship", "Brainwashing",
    "Brothel", "Brother-Sister Relationship", "Bullying", "Business",
    "Business Management", "Calm Protagonist", "Cannibalism", "Car Sex",
    "Carefree Protagonist", "Caring Protagonist", "Character Development", "Character Growth",
    "Chat Rooms", "Cheating", "Cheats", "Child Abuse",
    "Child Protagonist", "Child Rearing", "Childhood Friends", "Childhood Trauma",
    "Church", "Chuunibyou", "Cigars", "Class Differences",
    "Clever Protagonist", "Clones", "Clueless Female Lead", "Coercion",
    "Cohabitation", "College Life", "Comedic Undertone", "Comedy",
    "Coming of Age", "Command Spells", "Common Sense Alteration", "Competition",
    "Conglomerate", "Conspiracies", "Construction", "Contraception",
    "Contract", "Contracts", "Cooking", "Corrupt Official",
    "Corruption", "Court Intrigue", "Crafting", "Creampie",
    "Creatures", "Crime", "Crossdressing", "Crossover",
    "Crown Prince", "Cruel Protagonist", "Cuckolding", "Cultivation",
    "Cults", "Cunnilingus", "Cunning Protagonist", "Curses",
    "Cute Female Lead", "Cute Protagonist", "Cyberpunk", "Cynical Protagonist",
    "Dark", "Dating Sim", "Debt", "Degradation",
    "Demi-Humans", "Demon", "Demon Hunter", "Demon King",
    "Demons", "Dense Protagonist", "Depictions of Cruelty", "Detective",
    "Determined Protagonist", "Devils", "Devoted Love Interests", "Dimensional Travel",
    "Diplomacy", "Dirty Talk", "Disabilities", "Disciple",
    "Doctor", "Domination", "Double-jointed Characters", "Dragon",
    "Dragons", "Drama", "Dual Cultivation", "Dungeon",
    "Dungeons", "Dwarves", "Dystopia", "Dystopian",
    "Early Romance", "Elegant Female Lead", "Elemental Magic", "Elves",
    "Emotional Dependence", "Emotional Trauma", "Empire Building", "Entrepreneurship",
    "Eroge", "Escape", "Espionnage", "European Ambience",
    "Evolution", "Exhibitionism", "Exorcism", "Explicit Content",
    "Extra Protagonist", "Eyes of All Things", "Fallen Nobility", "Familiar",
    "Family", "Family Bonds", "Family Conflict", "Family Secrets",
    "Famous Protagonist", "Fan of Original Work", "Fantasy World", "Fate",
    "Fellatio", "Female Antagonist", "Female Lead", "Female Protagonist",
    "Female Protagonist as Love Interest", "Femdom", "Feminization", "Financial Hardship",
    "Firearms", "First Love", "First-person Narration", "First-time Intercourse",
    "Food Industry", "Forced Ejaculation", "Forced Servitude", "Forced Sex",
    "Foreknowledge", "Former Hero", "Found Family", "Fourth Wall Break",
    "Framing", "Friends with Benefits", "Friendship", "Futanari",
    "Gacha", "Game", "Game Elements", "Gamers",
    "Gaming", "Gangs", "Gate", "Gatekeeper",
    "Gates", "Gender Bender", "Gender Reversal", "Genius",
    "Genius Protagonist", "Ghost", "Goblins", "Goddess",
    "Goddesses", "Gods", "Gore", "Graduate Student",
    "Grooming", "Guide", "Guilds", "Handjob",
    "Handsome Male Lead", "Hardcore", "Hardworking Protagonist", "Harem",
    "Harem-seeking Protagonist", "Healer", "Heartwarming", "Hero",
    "Heroes", "Heroine", "Hidden Abilities", "Hidden Ability",
    "Hidden Identity", "Hidden Lineage", "Hidden Power", "Hiding True Abilities",
    "Hiding True Identity", "Historical", "Homunculus", "Horns",
    "Horror", "Human Experimentation", "Human Hunters", "Humiliation",
    "Humor", "Hunter", "Hunters", "Hypnosis",
    "Identity Crisis", "Identity Impersonation", "Idol Fan", "Idols",
    "Illiterate Protagonist", "Immortal", "Imperial Politics", "Incest",
    "Industrialization", "Infiltration", "Inner Evil", "Inquisitor",
    "Internet Broadcasting", "Interrogation", "Inventions", "Inventors",
    "Investigation", "Jealousy", "Joseon", "Kingdom Building",
    "Knight", "Knights", "Knowledge-based Power", "Korean Protagonist",
    "Lactation", "Lamb Transformation", "Law", "Leadership",
    "Level System", "Level Up", "Life Points", "Literature",
    "Loli", "Lone Survivor", "Loneliness", "Loner Protagonist",
    "Looting", "Love Interest Falls in Love First", "Love Triangle", "Loyal Subordinate",
    "Luck", "Mage", "Magic", "Magic Beasts",
    "Magic Sickness", "Magic Sword", "Magical Academy", "Magical Girls",
    "Magical Herb", "Magical Space", "Magical Technology", "Maid",
    "Maids", "Male Protagonist", "Male to Female", "Mana",
    "Management", "Manipulation", "Manipulative Characters", "Maritime",
    "Marriage", "Marriage of Convenience", "Martial Arts", "Masochistic Characters",
    "Massage", "Master", "Master-Servant Relationship", "Masturbation",
    "Matriarchy", "Mature", "Mature Protagonist", "Mechanical Arm",
    "Media", "Medical", "Medical Knowledge", "Medical Treatment",
    "Medieval", "Menstruation", "Mental Illness", "Mentorship",
    "Mercenaries", "Mercenary", "Merchant", "Metafiction",
    "Milf", "Military", "Mind Break", "Mind Control",
    "Misunderstanding", "Misunderstandings", "Misunderstood Protagonist", "Modern Day",
    "Modern Fantasy", "Modern Knowledge", "Modern Life", "Modern Weapons",
    "Money", "Money Grubber", "Money-making", "Monster Girl",
    "Monster Girls", "Monster Hunting", "Monster Invasion", "Monster Protagonist",
    "Monster Subordinate", "Monsters", "Mother-Daughter Relationship", "Multiple POV",
    "Multiple Protagonists", "Multiple Realms", "Munchkin", "Murim",
    "Mutation", "Mysterious Past", "Mystery", "Mythology",
    "Necromancer", "Netori", "Ninjas", "No-Incantation Magic",
    "Nobility", "Noble Protagonist", "Nobles", "Non-human Heroine",
    "Non-human Protagonist", "Northern Setting", "NPC", "NTR",
    "Nudity", "Nun", "Nuns", "Nurse",
    "Nymphs", "Obsession", "Obsessive Love", "Office Worker",
    "Office Workers", "Older Love Interests", "Onahole", "OneeShota",
    "Online Community", "Oral Sex", "Organized Crime", "Orphan",
    "Orphanage", "Orphans", "Otaku Protagonist", "Outdoor Sex",
    "Overpowered Abilities", "Overpowered Protagonist", "Overprotective Friend", "Overprotective Sibling",
    "Painting", "Paizuri", "Paladin", "Parental Love",
    "Parody", "Part-Time Job", "Party Dynamics", "Past Trauma",
    "Persona", "Perverted Protagonist", "Pet", "Pets",
    "Pheromones", "Philosophical", "Physical Search", "Pirates",
    "Point System", "Political", "Politics", "Poor Protagonist",
    "Possession", "Possessive Character", "Possessive Characters", "Possessive Love",
    "Possessive Love Interests", "Post-Apocalyptic", "Poverty", "Power Dynamics",
    "Power Fantasy", "Power Imbalance", "Power Struggle", "Pragmatic Protagonist",
    "Pregnancy", "Priest", "Princess", "Proactive Female",
    "Prodigy", "Prophecy", "Prostitution", "Protagonist Strong from the Start",
    "Psionics", "Psychic Powers", "Psychological", "Psychological Torture",
    "Public Exposure", "Quest", "Quests", "Quirky Characters",
    "R-18", "R19", "Rags to Riches", "Rape",
    "Reality Show", "Regression", "Regressor", "Reincarnated in a Game World",
    "Reincarnation", "Religion", "Religious", "Reluctant Hero",
    "Resource Management", "Revenge", "Reverse Rape", "Rivalry",
    "Rogue", "Romance", "Romantic Subplot", "Roommates",
    "Royalty", "Ruins", "Ruthless Protagonist", "Sabotage",
    "Sacrifice", "Sadistic Characters", "Saintess", "Saints",
    "Save/Load", "Scars", "Schemes And Conspiracies", "Scholar Protagonist",
    "School Life", "Second Chance", "Secret Identities", "Secret Identity",
    "Secret Organization", "Secret Relationship", "Secret Society", "Secrets",
    "Self-Acceptance", "Self-Discovery", "Selfish Protagonist", "Semen",
    "Separation Anxiety", "Servants", "Sex Friends", "Sex Toys",
    "Sexual Content", "Sexual Tension", "Shaman", "Shameless Protagonist",
    "Ships", "Shota", "Showbiz", "Siblings",
    "Sickly Characters", "Sisters", "Skill Assimilation", "Skills",
    "Slave", "Slave Harem", "Slave Protagonist", "Slavery",
    "Slice of Life", "Slow Romance", "Slum Setting", "Smart Couple",
    "Smoke Manipulation", "Smut", "Social Anxiety", "Social Commentary",
    "Social Media", "Soldiers", "Special Abilities", "Spirit Users",
    "Spirits", "Stat Points", "Status Window", "Steampunk",
    "Step-siblings", "Stocks", "Store Owner", "Strategic Battles",
    "Strategist", "Strategy", "Streamer", "Streaming",
    "Strong Female Lead", "Strong to Stronger", "Student", "Student-Teacher Relationship",
    "Submissive Male", "Submissive Protagonist", "Succubus", "Summoning",
    "Superheroes", "Supernatural", "Superpowers", "Survival",
    "Survival Game", "Sword And Magic", "Sword Master", "Sword Wielder",
    "Swords and Magic", "System", "Talented Female Lead", "Talented Protagonist",
    "Teacher-Student Relationship", "Teamwork", "Teasing", "Technological Gap",
    "Technology Gap", "Teleportation", "Tentacles", "Thief",
    "Thief Guild", "Three Kingdoms", "Time Loop", "Time Skip",
    "Time Travel", "Title", "Torture", "Tower",
    "Toxic Relationship", "Tragedy", "Tragic Past", "Training",
    "Transformation", "Transformation Ability", "Translation", "Transmigration",
    "Transported into a Game World", "Trauma", "Tsundere", "Tutorial Boss",
    "Twins", "Twisted Justice", "Tycoon", "Undead",
    "Underestimated Protagonist", "Unintended Consequences", "Urban Fantasy", "Vacation",
    "Vampire", "Vigilante", "Villain Resurgence", "Villainess",
    "Villainous Organization", "Villainous Role", "Villains", "Virgin",
    "Virtual Reality", "Voyeurism", "VTuber", "War",
    "Wars", "Weak Protagonist", "Weak to Strong", "Wealthy Character",
    "Wealthy Characters", "Weapon Master", "Web Drama", "Web Novel",
    "Werewolves", "Witches", "Workplace Romance", "World Building",
    "World Saving", "World Travel", "World Tree", "Worldline Manipulation",
    "Yandere", "Yuri", "Zombies",
}

-- ── Helpers ──────────────────────────────────────────────────────────────────

-- Shared libs load lazily: a top-level require_lib would drop the plugin from
-- old builds, so the failure is a visible message on the first call instead.
local _libs
local function LIB(id)
    if not _libs then _libs = {} end
    if _libs[id] then return _libs[id] end
    local ok, lib = pcall(require_lib, id)
    if not ok or type(lib) ~= "table" then
        if type(show_error) == "function" then
            show_error("Requires NoveLA update", "This plugin needs the shared library '" .. id .. "'")
        end
        error("Requires NoveLA update (require_lib: " .. id .. ")", 0)
    end
    _libs[id] = lib
    return lib
end

local function root()
    return (baseUrl:gsub("/+$", ""))
end

-- First value of a filter: the host may hand over a string or a one-item array.
local function single(v)
    if type(v) == "table" then v = v[1] end
    if v == nil then return "" end
    return string_trim(tostring(v))
end

local function list(v)
    if type(v) == "table" then return v end
    if v == nil or v == "" then return {} end
    return { tostring(v) }
end

-- "1,200" -> "1200": only the digits of a number typed in a text filter.
local function digits(v)
    return (string.gsub(single(v), "[^%d]", ""))
end

local function nowMs()
    if os_time then
        local ok, v = pcall(os_time)
        if ok and type(v) == "number" then return v end
    end
    return os.time() * 1000
end

-- 216 -> "216": ids are numbers in the library list and strings in the keys of its cover maps.
local function idKey(v)
    if type(v) == "number" then return string.format("%d", v) end
    return tostring(v)
end

-- 148 -> "148", 12.5 -> "12.5"
local function numText(n)
    if n == math.floor(n) then return string.format("%d", n) end
    return tostring(n)
end

-- 306521 -> "306,521"
local function groupDigits(n)
    local s = string.format("%d", n)
    local head = #s % 3
    local parts = {}
    if head > 0 then parts[#parts + 1] = string.sub(s, 1, head) end
    for i = head + 1, #s, 3 do parts[#parts + 1] = string.sub(s, i, i + 2) end
    return table.concat(parts, ",")
end

-- Lower case, with the curly quotes of the site's titles folded to plain ones so that "I'm" finds
-- "I’m". Used on both sides of every text comparison.
local function fold(s)
    s = string.lower(s or "")
    s = string.gsub(s, "\226\128[\152\153]", "'")
    s = string.gsub(s, "\226\128[\156\157]", '"')
    return s
end

-- Key used to match genres and tags ("Slice of Life" == "sliceoflife", "Sci-Fi" == "scifi").
local function norm(s)
    return (string.gsub(string.lower(s or ""), "[%s%-_]+", ""))
end

-- ── Errors ───────────────────────────────────────────────────────────────────

local NET_REASONS = {
    Timeout = "timed out",
    DnsFailure = "server not found, is there internet?",
    ResponseTooLarge = "the response is too large",
    Network = "network error",
}

local function failReason(r)
    if type(r) ~= "table" then return "no response" end
    if r.success then return "the site returned an empty page" end
    local code = tonumber(r.code)
    if code and code > 0 then
        if code == 429 then return "HTTP 429: too many requests, wait a few minutes" end
        return "HTTP " .. string.format("%d", code)
    end
    return NET_REASONS[r.errorType] or tostring(r.errorType or "network error")
end

-- Logs why a page did not load.
local function reportFailure(r, url)
    log_error(SITE .. ": could not load " .. url .. " (" .. failReason(r) .. ").")
end

-- A page that loaded but is not the expected one: a plain notice with the address, so the person
-- can see what the site shows.
local function reportBadPage(url, what)
    if not show_error then return end
    show_error(SITE, "The " .. what .. " page does not contain the expected content. Open it in the built-in browser to see what the site shows.", url)
    return nil
end

-- GET that logs its own failure (book page, chapter list). Returns the body or nil.
local function fetch(url)
    local r = http_get(url)
    if r and r.success and r.body and r.body ~= "" then return r.body, r end
    reportFailure(r, url)
    return nil, r
end

-- GET for lists and searches: it does NOT report. An empty page after a failed request is turned
-- by the app into its own network / Cloudflare error, whose button solves the check and retries by
-- itself; a show_error here would replace that.
local function quietFetch(url)
    local r = http_get(url)
    if r and r.success and r.body and r.body ~= "" then return r.body, r end
    return nil, r
end

-- ── Page data ────────────────────────────────────────────────────────────────

local FLIGHT_OPEN = 'self.__next_f.push([1,"'

-- The data stream of a page: the JSON string of every <script>self.__next_f.push([1,"..."])</script>
-- chunk, decoded and joined. A raw "<" never appears inside those strings, so the closing quote
-- followed by "])</script>" is unambiguous.
local function flightStream(html)
    local parts, pos = {}, 1
    while true do
        local s, e = string.find(html, FLIGHT_OPEN, pos, true)
        if not s then break end
        local cs, ce = string.find(html, '"%]%)%s*</script>', e + 1)
        if not cs then break end
        local decoded = json_parse('["' .. string.sub(html, e + 1, cs - 1) .. '"]')
        local piece = type(decoded) == "table" and decoded[1] or nil
        if type(piece) == "string" then parts[#parts + 1] = piece end
        pos = ce + 1
    end
    return table.concat(parts)
end

-- The stream is made of rows "<id>:<json>", one per line. Returns the JSON of the row that holds
-- position `at`, and the position where that row ends.
local function rowJson(stream, at)
    local startAt = 1
    while true do
        local nl = string.find(stream, "\n", startAt, true)
        if not nl or nl >= at then break end
        startAt = nl + 1
    end
    local endAt = string.find(stream, "\n", at, true) or (#stream + 1)
    local row = string.sub(stream, startAt, endAt - 1)
    local colon = string.find(row, ":", 1, true)
    if not colon then return nil, endAt end
    return string.sub(row, colon + 1), endAt
end

-- First table inside `v` (a few levels down at most) that holds `key`. A JSON array comes back with
-- holes where it had nulls, so it is walked with pairs.
local function findProps(v, key, depth)
    if type(v) ~= "table" then return nil end
    if v[key] ~= nil then return v end
    if depth <= 0 then return nil end
    for _, child in pairs(v) do
        if type(child) == "table" then
            local found = findProps(child, key, depth - 1)
            if found then return found end
        end
    end
    return nil
end

-- The props of the page component whose row holds `marker`: for example '"projects":' finds the
-- row that carries the library and returns the table with the key "projects". A row that has the
-- marker but not the right data (the same key used for something else) is skipped.
local function flightProps(stream, marker, key, accept)
    local from = 1
    while true do
        local at = string.find(stream, marker, from, true)
        if not at then return nil end
        local json, rowEnd = rowJson(stream, at)
        if json then
            local props = findProps(json_parse(json), key, 4)
            if props and (not accept or accept(props)) then return props end
        end
        from = rowEnd + 1
    end
end

-- ── Settings ─────────────────────────────────────────────────────────────────

local function getHome()
    local v = get_preference and get_preference(HOME_KEY) or nil
    for _, c in ipairs(HOME_CHOICES) do
        if v == c[1] then return v end
    end
    return "views_desc"
end

function getSettingsSchema()
    local options = {}
    for _, c in ipairs(HOME_CHOICES) do
        options[#options + 1] = { value = c[1], label = c[2] }
    end
    return {
        { key = HOME_KEY, type = "select", label = "Default list", current = getHome(), options = options },
    }
end

-- ── Library ──────────────────────────────────────────────────────────────────

local _snap = nil     -- the library as last read: { rows, bySlug, genres, tags, at, serial }
local _serial = 0

-- Names of a genre / tag list. The site's own page also accepts a comma separated string.
local function toNames(v)
    local out = {}
    if type(v) == "table" then
        for _, x in ipairs(v) do
            if type(x) == "string" then
                x = string_clean(x)
                if x ~= "" then out[#out + 1] = x end
            end
        end
    elseif type(v) == "string" then
        for part in string.gmatch(v, "[^,]+") do
            local name = string_clean(part)
            if name ~= "" then out[#out + 1] = name end
        end
    end
    return out
end

-- Adds a name once ("Sci-Fi" and "sci fi" count as the same).
local function addName(seen, names, name)
    local key = norm(name)
    if key ~= "" and not seen[key] then
        seen[key] = true
        names[#names + 1] = name
    end
end

local function byName(a, b)
    local x, y = fold(a), fold(b)
    if x ~= y then return x < y end
    return a < b
end

-- "2026-12-10T21:00:00.03362+00:00" -> "2026-12-10T21:00:00": sorts like a date, whatever the
-- length of the fraction.
local function dateKey(v)
    if type(v) ~= "string" then return "" end
    return string.sub(v, 1, 19)
end

-- The library page: its data carries every novel (id, title, slug, short_synopsis, author, genres,
-- tags, total_chapters, completed, view_count, created_at, last_updated_at...) and two maps from
-- the novel id to its cover and square images.
local function readCatalog(html)
    local props = flightProps(flightStream(html), '"projects":', "projects", function(p)
        return type(p.projects) == "table" and type(p.projects[1]) == "table"
    end)
    if not props then return nil end
    local covers  = type(props.coverImageUrls)  == "table" and props.coverImageUrls  or {}
    local squares = type(props.squareImageUrls) == "table" and props.squareImageUrls or {}

    local rows, bySlug = {}, {}
    local genreSeen, tagSeen, genreNames, tagNames = {}, {}, {}, {}
    for _, p in ipairs(props.projects) do
        if type(p) == "table" and type(p.slug) == "string" and p.slug ~= "" and not bySlug[p.slug] then
            local title = type(p.title) == "string" and string_clean(p.title) or ""
            if title == "" then title = p.slug end
            local author = type(p.author) == "string" and string_clean(p.author) or ""
            local synopsis = type(p.short_synopsis) == "string" and string_clean(p.short_synopsis) or ""
            local genres, tags = toNames(p.genres), toNames(p.tags)
            local id = p.id ~= nil and idKey(p.id) or ""
            local cover = covers[id]
            if type(cover) ~= "string" or cover == "" then cover = squares[id] end
            if type(cover) ~= "string" then cover = "" end

            local row = {
                slug = p.slug,
                title = title,
                titleKey = fold(title),
                author = author,
                authorKey = fold(author),
                cover = cover,
                views = tonumber(p.view_count) or 0,
                chapters = tonumber(p.total_chapters) or 0,
                updated = dateKey(p.last_updated_at),
                created = dateKey(p.created_at),
                completed = p.completed == true,
                genreSet = {},
                tagSet = {},
            }
            for _, g in ipairs(genres) do
                row.genreSet[norm(g)] = true
                addName(genreSeen, genreNames, g)
            end
            for _, t in ipairs(tags) do
                row.tagSet[norm(t)] = true
                addName(tagSeen, tagNames, t)
            end
            -- What the search box looks through. Fields are joined with a line break, which no
            -- typed word contains, so a word never matches across two fields.
            row.haystack = fold(title .. "\n" .. synopsis .. "\n" .. table.concat(genres, "\n")
                .. "\n" .. table.concat(tags, "\n"))
            rows[#rows + 1] = row
            bySlug[p.slug] = row
        end
    end
    if #rows == 0 then return nil end
    table.sort(genreNames, byName)
    table.sort(tagNames, byName)
    return { rows = rows, bySlug = bySlug, genres = genreNames, tags = tagNames }
end

-- The copy of the library every list works on. `wantFresh` is true for the first page of a list.
-- A failed request gives nil without a notice of its own (the app shows its native error); a page
-- that loaded but holds no library is reported.
local function loadSnapshot(wantFresh)
    local now = nowMs()
    if _snap then
        local age = now - _snap.at
        local limit = wantFresh and SNAP_FRESH_MS or SNAP_KEEP_MS
        if age >= 0 and age <= limit then return _snap end
    end
    local url = root() .. "/series"
    local body = quietFetch(url)
    if not body then return nil end
    local snap = readCatalog(body)
    if not snap then
        log_error("dreamytranslations: no library data in " .. url)
        reportBadPage(url, "library")
        return nil
    end
    _serial = _serial + 1
    snap.at, snap.serial = now, _serial
    _snap = snap
    return snap
end

-- ── Catalog ──────────────────────────────────────────────────────────────────

local function emptyPage()
    return { items = {}, hasNext = false }
end

local function bookUrlOf(slug)
    return root() .. "/novel/" .. slug
end

-- Page `index` (0-based) of an ordered list of novels, 15 at a time.
local function pageOf(rows, index)
    local first = index * PAGE_SIZE
    local items = {}
    for i = first + 1, math.min(first + PAGE_SIZE, #rows) do
        local r = rows[i]
        local item = { title = r.title, url = bookUrlOf(r.slug) }
        if r.cover ~= "" then item.cover = r.cover end
        if r.author ~= "" then item.author = r.author end
        items[#items + 1] = item
    end
    return { items = items, hasNext = first + PAGE_SIZE < #rows }
end

-- Set of the normalised names a filter holds, and how many.
local function keySet(values)
    local set, n = {}, 0
    for _, v in ipairs(list(values)) do
        local k = norm(tostring(v))
        if k ~= "" and not set[k] then
            set[k] = true
            n = n + 1
        end
    end
    return set, n
end

-- What a request asks for: the words of the search text and every filter, ready to compare.
local function buildSpec(filters, query)
    local spec = { query = fold(string_clean(query or "")), words = {} }
    for w in string.gmatch(spec.query, "%S+") do spec.words[#spec.words + 1] = w end
    local status = single(filters["status"])
    spec.status = (status == "completed" or status == "ongoing") and status or ""
    spec.genresIn,  spec.nGenresIn  = keySet(filters["genres_included"])
    spec.genresOut, spec.nGenresOut = keySet(filters["genres_excluded"])
    spec.tagsIn,    spec.nTagsIn    = keySet(filters["tags_included"])
    spec.tagsOut,   spec.nTagsOut   = keySet(filters["exclude_tags_included"])
    -- The site's own filters match ANY selected genre or tag; "and" asks for all of them.
    spec.allGenres = single(filters["genre_mode"]) == "and"
    spec.allTags   = single(filters["tag_mode"]) == "and"
    spec.author = fold(string_clean(single(filters["author"])))
    spec.minCh = tonumber(digits(filters["chapters_min"]))
    spec.maxCh = tonumber(digits(filters["chapters_max"]))
    return spec
end

local function hasSome(rowSet, wanted)
    for k in pairs(wanted) do
        if rowSet[k] then return true end
    end
    return false
end

local function hasAll(rowSet, wanted)
    for k in pairs(wanted) do
        if not rowSet[k] then return false end
    end
    return true
end

local function allows(rowSet, wanted, n, needAll)
    if n == 0 then return true end
    if needAll then return hasAll(rowSet, wanted) end
    return hasSome(rowSet, wanted)
end

local function matches(row, spec)
    if spec.status == "completed" and not row.completed then return false end
    if spec.status == "ongoing" and row.completed then return false end
    if spec.minCh and row.chapters < spec.minCh then return false end
    if spec.maxCh and row.chapters > spec.maxCh then return false end
    if spec.author ~= "" and not string.find(row.authorKey, spec.author, 1, true) then return false end
    for _, w in ipairs(spec.words) do
        if not string.find(row.haystack, w, 1, true) then return false end
    end
    if not allows(row.genreSet, spec.genresIn, spec.nGenresIn, spec.allGenres) then return false end
    if spec.nGenresOut > 0 and hasSome(row.genreSet, spec.genresOut) then return false end
    if not allows(row.tagSet, spec.tagsIn, spec.nTagsIn, spec.allTags) then return false end
    if spec.nTagsOut > 0 and hasSome(row.tagSet, spec.tagsOut) then return false end
    return true
end

-- How well a novel answers the search text: 0 the title starts with it, 1 it is inside the title,
-- 2 every word is inside the title, 3 it was found through the synopsis, genres or tags.
local function relevance(row, spec)
    local q = spec.query
    if q == "" then return 0 end
    local at = string.find(row.titleKey, q, 1, true)
    if at == 1 then return 0 end
    if at then return 1 end
    for _, w in ipairs(spec.words) do
        if not string.find(row.titleKey, w, 1, true) then return 3 end
    end
    return 2
end

local SORT_FIELD = { views = "views", chapters = "chapters", updated = "updated", created = "created", title = "titleKey" }

-- Comparison for table.sort. Ties are broken by title and then address, so the order is total and
-- the same on every page of a list.
local function sorter(sortKey, rank)
    if sortKey == "relevance" then
        return function(a, b)
            local ra, rb = rank[a], rank[b]
            if ra ~= rb then return ra < rb end
            if a.views ~= b.views then return a.views > b.views end
            if a.titleKey ~= b.titleKey then return a.titleKey < b.titleKey end
            return a.slug < b.slug
        end
    end
    local name, dir = string.match(sortKey, "^(%a+)_(%a+)$")
    local field = SORT_FIELD[name or ""] or "views"
    local ascending = dir == "asc"
    return function(a, b)
        local x, y = a[field], b[field]
        if x ~= y then
            if ascending then return x < y end
            return x > y
        end
        if a.titleKey ~= b.titleKey then return a.titleKey < b.titleKey end
        return a.slug < b.slug
    end
end

local function selectRows(snap, spec, sortKey)
    local rows = {}
    for _, row in ipairs(snap.rows) do
        if matches(row, spec) then rows[#rows + 1] = row end
    end
    local rank = nil
    if sortKey == "relevance" then
        rank = {}
        for _, row in ipairs(rows) do rank[row] = relevance(row, spec) end
    end
    table.sort(rows, sorter(sortKey, rank))
    return rows
end

local SORT_KNOWN = {}
for _, s in ipairs(SORTS) do SORT_KNOWN[s[1]] = true end

local function resolveSort(key, hasQuery)
    if not SORT_KNOWN[key] then key = getHome() end
    if key == "relevance" and not hasQuery then key = "views_desc" end
    return key
end

local function runCatalog(index, filters, query, sortKey)
    index = math.floor(tonumber(index) or 0)
    if index < 0 then index = 0 end
    local snap = loadSnapshot(index == 0)
    if not snap then return emptyPage() end
    return pageOf(selectRows(snap, buildSpec(filters, query), sortKey), index)
end

-- The list the plugin opens with (Settings -> "Default list").
function getCatalogList(index)
    return runCatalog(index, {}, "", getHome())
end

-- Plain text search: the best matches first.
function getCatalogSearch(index, query)
    local q = string_trim(query or "")
    if q == "" then return getCatalogList(index) end
    return runCatalog(index, {}, q, "relevance")
end

-- ── Filters ──────────────────────────────────────────────────────────────────

local function anyOption(label)
    return { value = "any", label = label }
end

local function modeOptions()
    return {
        { value = "or",  label = "Any selected (OR)" },
        { value = "and", label = "All selected (AND)" },
    }
end

-- The host asks for the list again on every filtered request. It only changes with the "Default
-- list" setting and with the genres and tags of the library, which are read from the library
-- itself once it has been loaded.
local _filterList, _filterKey = nil, nil

function getFilterList()
    local home = getHome()
    local snap = _snap
    local cacheKey = home .. "|" .. string.format("%d", snap and snap.serial or 0)
    if _filterList and _filterKey == cacheKey then return _filterList end

    local genreNames = snap and snap.genres or STATIC_GENRES
    local tagNames   = snap and snap.tags   or STATIC_TAGS
    local sortOptions, genreOptions, tagOptions = {}, {}, {}
    for _, s in ipairs(SORTS) do
        sortOptions[#sortOptions + 1] = { value = s[1], label = s[2] }
    end
    for _, g in ipairs(genreNames) do
        genreOptions[#genreOptions + 1] = { value = g, label = g }
    end
    for _, t in ipairs(tagNames) do
        tagOptions[#tagOptions + 1] = { value = t, label = t }
    end

    _filterList = {
        { type = "select", key = "sort", label = "Sort By", defaultValue = home, options = sortOptions },
        {
            type = "select", key = "status", label = "Status", defaultValue = "any",
            options = {
                anyOption("Any status"),
                { value = "ongoing",   label = "Ongoing" },
                { value = "completed", label = "Completed" },
            }
        },
        { type = "tristate", key = "genres", label = "Genres", options = genreOptions },
        {
            type = "select", key = "genre_mode", label = "Genres must match", defaultValue = "or",
            options = modeOptions()
        },
        { type = "tag_input", key = "tags", label = "Include tags", allowCustom = true, options = tagOptions },
        {
            type = "select", key = "tag_mode", label = "Tags must match", defaultValue = "or",
            options = modeOptions()
        },
        { type = "tag_input", key = "exclude_tags", label = "Exclude tags", allowCustom = true, options = tagOptions },
        { type = "text", key = "author",       label = "Author",       defaultValue = "" },
        { type = "text", key = "chapters_min", label = "Min chapters", defaultValue = "" },
        { type = "text", key = "chapters_max", label = "Max chapters", defaultValue = "" },
    }
    _filterKey = cacheKey
    return _filterList
end

function getCatalogFiltered(index, filters)
    filters = filters or {}
    local query = single(filters["_query"])
    local sortKey = resolveSort(single(filters["sort"]), query ~= "")
    return runCatalog(index, filters, query, sortKey)
end

-- ── Book page ────────────────────────────────────────────────────────────────

-- Address of the book without query, fragment or trailing slash (the site's own form).
local function bookBase(url)
    local u = string.match(url or "", "^([^?#]*)") or url or ""
    return (string.gsub(u, "/+$", ""))
end

local function slugOf(url)
    return string.match(url or "", "/novel/([^/?#]+)")
end

-- The title the site stores for a chapter that ends with a picture carries a marker, "Title
-- (Illustration)", that the site itself does not show.
local function chapterTitle(t)
    t = string_clean(type(t) == "string" and t or "")
    t = string.gsub(t, "%s*%([Ii]llustrations?%)%s*$", "")
    return string_trim(t)
end

-- The index of the book's chapters as the page carries it: { id, title, index, free }, oldest first.
local function readChapters(entries)
    local out, seen = {}, {}
    for _, c in ipairs(entries) do
        if type(c) == "table" then
            local index = tonumber(c.index)
            if index and not seen[index] then
                seen[index] = true
                out[#out + 1] = { index = index, title = chapterTitle(c.title), free = c.free ~= false }
            end
        end
    end
    return out
end

-- Everything the book page's data says: { project, title, coverUrl, totalViews, total, chapters }.
-- A page without that data (the site changed, an error page) gives an empty table.
local function readBook(html)
    local info = {}
    local props = flightProps(flightStream(html), '"project":', "project", function(p)
        return type(p.project) == "table" and type(p.project.title) == "string"
    end)
    if props then
        info.project = props.project
        info.title = string_clean(props.project.title)
        if type(props.coverUrl) == "string" then info.coverUrl = props.coverUrl end
        info.totalViews = tonumber(props.totalViews)
        info.total = tonumber(props.project.total_chapters)
        if type(props.chapters) == "table" then info.chapters = readChapters(props.chapters) end
    end
    return info
end

-- The getters of a book all read the same page; it is decoded once for as long as the app hands
-- the very same page over.
local _bookBody, _bookInfo = nil, nil

local function parseBook(html)
    if _bookInfo == nil or _bookBody ~= html then
        _bookInfo = readBook(html)
        _bookBody = html
    end
    return _bookInfo
end

-- <a data-chapter-index="N" href="/novel/<slug>/chapter/N"><span>Ch. N</span><p>Title</p>...</a>: the
-- rows the page itself lists, which are the free chapters.
local function chaptersFromDom(html)
    local out, seen = {}, {}
    for _, a in ipairs(html_select(html, "a[data-chapter-index]")) do
        local index = tonumber(string.match(a:attr("data-chapter-index"), "%d+"))
        if index and not seen[index] then
            seen[index] = true
            local p = a:select("p")[1]
            out[#out + 1] = { index = index, title = chapterTitle(p and p.text or ""), free = true }
        end
    end
    return out
end

-- Rows of a book's chapter index. The data of the page comes first; when it holds fewer chapters
-- than the book declares, or none, the rows the page itself lists complete it.
local function chapterRows(info, html)
    local rows = info.chapters
    if rows and not (info.total and #rows < info.total) then return rows end
    local merged, have = {}, {}
    for _, c in ipairs(rows or {}) do
        merged[#merged + 1] = c
        have[c.index] = true
    end
    for _, c in ipairs(chaptersFromDom(html)) do
        if not have[c.index] then merged[#merged + 1] = c end
    end
    return merged
end

-- "<Book> - Dreamy Translations" -> "<Book>" (only when the title has the site's name, so an error
-- page is never taken for a book).
local function pageTitle(html)
    local t = html_select_first(html, "title")
    local text = t and string_clean(t.text) or ""
    local name = string.match(text, "^(.-)%s*%-%s*Dreamy Translations$")
    return name and string_trim(name) or ""
end

-- Paragraphs of the synopsis: one blank line between them, no stray spaces.
local function tidyParagraphs(text)
    text = string.gsub(text or "", "\r\n?", "\n")
    local out, blank = {}, false
    for line in string.gmatch(text .. "\n", "(.-)\n") do
        local cleaned = string_clean(line)
        if cleaned == "" then
            blank = #out > 0
        else
            if blank then
                out[#out + 1] = ""
                blank = false
            end
            out[#out + 1] = cleaned
        end
    end
    return table.concat(out, "\n")
end

-- Book page. MiruTime shares one GET between the getters of book() and drops it afterwards, so
-- nothing is kept here (a cache of this plugin would outlive the call and show old data). Only
-- the title getter reports a failure: it runs first and book() stops there.
local function fetchBookPage(url, report)
    if report then return (fetch(url)) end
    return (quietFetch(url))
end

function getBookTitle(bookUrl)
    local url = bookBase(bookUrl)
    local body = fetchBookPage(url, true)
    if not body then return nil end
    local title = parseBook(body).title or ""
    if title == "" then title = pageTitle(body) end
    if title ~= "" then return title end
    -- The page loaded but is not a book page (an error page...).
    reportBadPage(url, "book")
    return nil
end

function getBookCoverImageUrl(bookUrl)
    local url = bookBase(bookUrl)
    local body = fetchBookPage(url)
    if not body then return nil end
    local cover = parseBook(body).coverUrl or ""
    if cover == "" then
        local row = _snap and _snap.bySlug[slugOf(url) or ""]
        cover = row and row.cover or ""
    end
    if cover == "" then cover = html_attr(body, "meta[property='og:image']", "content") end
    return cover ~= "" and cover or nil
end

function getBookDescription(bookUrl)
    local body = fetchBookPage(bookBase(bookUrl))
    if not body then return nil end
    local pr = parseBook(body).project
    local text = ""
    if pr then
        text = tidyParagraphs(type(pr.synopsis) == "string" and pr.synopsis or "")
        if text == "" then
            text = tidyParagraphs(type(pr.short_synopsis) == "string" and pr.short_synopsis or "")
        end
    end
    if text == "" then
        text = tidyParagraphs(html_attr(body, "meta[name='description']", "content"))
    end
    return text ~= "" and text or nil
end

-- Site genres first, then the novel's tags (a name that is both is kept once).
function getBookGenres(bookUrl)
    local body = fetchBookPage(bookBase(bookUrl))
    if not body then return {} end
    local pr = parseBook(body).project
    if not pr then return {} end
    local out, seen = {}, {}
    for _, name in ipairs(toNames(pr.genres)) do addName(seen, out, name) end
    for _, name in ipairs(toNames(pr.tags)) do addName(seen, out, name) end
    return out
end

function getBookStatus(bookUrl)
    local body = fetchBookPage(bookBase(bookUrl))
    if not body then return nil end
    local pr = parseBook(body).project
    if not pr or type(pr.completed) ~= "boolean" then return nil end
    return LIB("meta").status(pr.completed and "Completed" or "Ongoing")
end

function getBookAuthor(bookUrl)
    local body = fetchBookPage(bookBase(bookUrl))
    if not body then return nil end
    local pr = parseBook(body).project
    local author = pr and type(pr.author) == "string" and string_clean(pr.author) or ""
    return author ~= "" and author or nil
end

-- Date of the last update, "YYYY-MM-DD". The book page does not carry it; the library list does,
-- so it is only known while a recent copy of that list is at hand.
function getBookLastUpdate(bookUrl)
    local slug = slugOf(bookUrl)
    local row = slug and _snap and _snap.bySlug[slug] or nil
    if not row or row.updated == "" then return nil end
    if nowMs() - _snap.at > SNAP_KEEP_MS then return nil end
    return LIB("meta").normalizeDate(row.updated)
end

function getBookExtras(bookUrl)
    local body = fetchBookPage(bookBase(bookUrl))
    if not body then return nil end
    local info = parseBook(body)
    local extras = {}
    local rows = info.chapters
    local count = rows and #rows or info.total or 0
    if count > 0 then
        local text = string.format("%d", count)
        if rows then
            local free = 0
            for _, c in ipairs(rows) do
                if c.free then free = free + 1 end
            end
            if free < #rows then
                text = text .. " (" .. string.format("%d", free) .. " free, "
                    .. string.format("%d", #rows - free) .. " premium)"
            end
        end
        extras["Chapters"] = text
    end
    if info.totalViews and info.totalViews > 0 then extras["Views"] = groupDigits(info.totalViews) end
    if next(extras) == nil then return nil end
    return extras
end

-- ── Chapter list ─────────────────────────────────────────────────────────────

-- Direct requests on purpose: both functions below must see the live page, never a cached copy.
function getChapterList(bookUrl)
    local url = bookBase(bookUrl)
    local body = fetch(url)
    if not body then
        log_error("dreamytranslations: could not load chapter list for " .. url)
        return nil
    end
    local info = parseBook(body)
    local rows = chapterRows(info, body)

    local free = {}
    for _, c in ipairs(rows) do
        if c.free then free[#free + 1] = c end
    end

    if #free == 0 then
        if #rows > 0 then
            -- Returning an empty list would make the app store the book as having no chapters.
            if show_error then
                show_error(SITE, "All chapters of this novel are premium: the site only gives their text to accounts that unlocked them, so the plugin cannot open them.", url)
                return nil
            end
            return nil
        end
        -- The data says the book has no chapters yet.
        if info.project and info.chapters ~= nil then return {} end
        -- Anything else is an odd page (an error page...).
        log_error("dreamytranslations: 0 chapters in " .. url)
        reportBadPage(url, "chapter list")
        return nil
    end

    table.sort(free, function(a, b) return a.index < b.index end)
    local chapters = {}
    for _, c in ipairs(free) do
        local n = numText(c.index)
        local label = "Chapter " .. n
        if c.title ~= "" then label = label .. ": " .. c.title end
        chapters[#chapters + 1] = { title = label, url = url .. "/chapter/" .. n }
    end
    return chapters
end

-- Cheap probe the app compares with the one it stored to decide whether the list must be fetched
-- again: how many chapters are free, the highest free one and how many the book has in all.
function getChapterListHash(bookUrl)
    local r = http_get(bookBase(bookUrl))
    if not r or not r.success or not r.body or r.body == "" then return nil end
    local rows = chapterRows(parseBook(r.body), r.body)
    local free, top = 0, 0
    for _, c in ipairs(rows) do
        if c.free then
            free = free + 1
            if c.index > top then top = c.index end
        end
    end
    if free == 0 then return nil end
    return string.format("%d", free) .. ":" .. numText(top) .. ":" .. string.format("%d", #rows)
end

-- ── Chapter text ─────────────────────────────────────────────────────────────

-- A line made only of marks ("****", "---", "* * *"): a scene break.
local SCENE_MARK_PATTERN = "^[%*%-_=~#%s]+$"
local function isSceneBreak(line)
    if string.find(line, SCENE_MARK_PATTERN) == nil then return false end
    local _, marks = string.gsub(line, "[%*%-_=~#]", "")
    return marks >= 3
end

-- Lines that advertise the site are watermarks, not story text.
local function isWatermark(line)
    local low = string.lower(line)
    return string.find(low, "dreamy-translations", 1, true) ~= nil
        or string.find(low, "dreamytranslations", 1, true) ~= nil
end

-- The page loaded but holds no chapter text: say why as well as the page allows.
local function reportMissingChapter(html, url)
    if not show_error then return end
    if string.find(html, 'hasAccess\\":false', 1, true) or string.find(html, '"hasAccess":false', 1, true) then
        show_error(SITE, "This chapter is premium: the site only gives its text to accounts that unlocked it, so the plugin cannot read it.", url)
        return nil
    end
    show_error(SITE, "The chapter page does not contain the text. Open it in the built-in browser to see what the site shows.", url)
    return nil
end

-- <article class="chapter-content"><div class="paragraph"><p class="line">...</p></div>...</article>
-- The last block of a chapter with an illustration holds the image and its caption ("#Name"): both
-- are left out.
function getChapterText(html, url)
    html = html or ""
    local article = html_select_first(html, "article.chapter-content")
    if not article then article = html_select_first(html, ".chapter-content") end
    if not article then
        reportMissingChapter(html, url)
        return ""
    end

    local lines = {}
    local function add(p, dropCaption)
        local line = string_clean((p.html and html_text(p.html)) or p.text or "")
        if line == "" then return end
        if dropCaption and string.sub(line, 1, 1) == "#" then return end
        if isWatermark(line) then return end
        if isSceneBreak(line) then line = "* * *" end
        lines[#lines + 1] = line
    end

    local blocks = article:select("div.paragraph")
    if #blocks > 0 then
        for _, block in ipairs(blocks) do
            local hasImage = #block:select("img") > 0
            for _, p in ipairs(block:select("p")) do add(p, hasImage) end
        end
    else
        -- A page without the site's paragraph blocks: every <p> of the article.
        for _, p in ipairs(article:select("p")) do add(p, false) end
    end

    local text = table.concat(lines, "\n\n")
    if text == "" then reportMissingChapter(html, url) end
    return text
end
