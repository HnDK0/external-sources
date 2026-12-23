-- ============================================================================
-- Azure Chronicles - MiruTime plugin (content type: novel)
-- https://azurechronicles.com  -  translated web novels and light novels
--
-- Runtime: LuaJ 3.0.1 (Lua 5.2 syntax). There is no // operator, no bitwise
-- operators and no utf8 library; use table.unpack (no global unpack).
-- Keep this file ASCII-only (the lock icon below is written as UTF-8 bytes).
--
-- Routes used (all observed in recorded browser traffic of the site):
--   latest feed     GET  /latest/[page/N/]                  novels by last chapter
--   catalog/search  GET  /series/[page/N/]?q=&type=&status=&sort=&genre[]=&tag[]=
--                        The server renders the filtered results into the page
--                        (its own script never re-queries on load), so no AJAX
--                        and no nonce are needed here.
--   novel details   GET  /novel/<slug>/                     HTML
--   chapter list    page 1 is inside the novel page; the others come from
--                   POST /wp-admin/admin-ajax.php action=ac_novel_chapter_page
--                   (the nonce is read from the same novel page)
--   chapter text    GET  /novel/<slug>/chapter-N/           text in #ac-chapter-prose
--
-- Locked chapters: many recent chapters cost coins (or become free after a
-- delay). They cannot be read without a logged-in session. The plugin lets the
-- user mark them, show them plainly or hide them (plugin setting), and when a
-- locked chapter is opened it shows a message with a button that opens the
-- chapter in the in-app browser: the browser and the plugin share cookies, so
-- logging in or unlocking there makes the chapter readable here.
-- ============================================================================

id = "azurechronicles"
name = "Azure Chronicles"
version = "1.0.0"
baseUrl = "https://azurechronicles.com"
language = "en"
icon = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/azurechronicles.png"
search_filters = true
referer = "https://azurechronicles.com/"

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
local NOVEL_TTL = 60            -- seconds a parsed novel page stays cached
local MAX_CACHED_NOVELS = 16    -- keeps the cache bounded
local MAX_CHAPTER_PAGES = 400   -- hard stop for the chapter pager (100 per page)
-- Preferences are shared by every plugin, so the key carries the plugin id.
local LOCK_PREF = "azurechronicles_locked_chapters"
local LOCK_ICON = "\240\159\148\146"    -- U+1F512 lock, as UTF-8 bytes

local VALID_TYPE = { ["novel"] = true, ["light-novel"] = true }
local VALID_STATUS = { ["ongoing"] = true, ["completed"] = true }
-- Sort keys of the series archive; "latest" and "newest" send no sort at all
-- (newest is the archive default) but only "latest" selects the /latest/ feed.
local VALID_SORT = {
  ["latest"] = true, ["newest"] = true, ["rating"] = true, ["views"] = true,
  ["oldest"] = true, ["title"] = true, ["chapters"] = true,
}

-- { slug, label } pairs taken from the site's own filter form.
local GENRES = {
  { "action", "Action" },
  { "adult", "Adult" },
  { "adventure", "Adventure" },
  { "comedy", "Comedy" },
  { "drama", "Drama" },
  { "ecchi", "Ecchi" },
  { "fantasy", "Fantasy" },
  { "gender-bender", "Gender Bender" },
  { "harem", "Harem" },
  { "historical", "Historical" },
  { "horror", "Horror" },
  { "josei", "Josei" },
  { "martial-arts", "Martial Arts" },
  { "mature", "Mature" },
  { "mecha", "Mecha" },
  { "mystery", "Mystery" },
  { "psychological", "Psychological" },
  { "romance", "Romance" },
  { "school-life", "School Life" },
  { "sci-fi", "Sci-fi" },
  { "seinen", "Seinen" },
  { "shoujo", "Shoujo" },
  { "shoujo-ai", "Shoujo Ai" },
  { "shounen", "Shounen" },
  { "shounen-ai", "Shounen Ai" },
  { "slice-of-life", "Slice of Life" },
  { "supernatural", "Supernatural" },
  { "tragedy", "Tragedy" },
  { "wuxia", "Wuxia" },
  { "xianxia", "Xianxia" },
  { "xuanhuan", "Xuanhuan" },
  { "yuri", "Yuri" },
}

local TAGS = {
  { "ability-steal", "Ability Steal" },
  { "abusive-characters", "Abusive Characters" },
  { "adapted-to-manhwa", "Adapted to Manhwa" },
  { "alchemy", "Alchemy" },
  { "antihero-protagonist", "Antihero Protagonist" },
  { "aristocracy", "Aristocracy" },
  { "army", "Army" },
  { "army-building", "Army Building" },
  { "arranged-marriage", "Arranged Marriage" },
  { "artifacts", "Artifacts" },
  { "assassins", "Assassins" },
  { "battle-academy", "Battle Academy" },
  { "battle-competition", "Battle Competition" },
  { "brotherhood", "Brotherhood" },
  { "bullying", "Bullying" },
  { "business-management", "Business Management" },
  { "calm-protagonist", "Calm Protagonist" },
  { "character-growth", "Character Growth" },
  { "cheats", "Cheats" },
  { "childcare", "Childcare" },
  { "clever-protagonist", "Clever Protagonist" },
  { "comedic-undertone", "Comedic Undertone" },
  { "contracts", "Contracts" },
  { "corruption", "Corruption" },
  { "cruel-characters", "Cruel Characters" },
  { "cultivation", "Cultivation" },
  { "cunning-protagonist", "Cunning Protagonist" },
  { "dark", "Dark" },
  { "death", "Death" },
  { "death-of-loved-ones", "Death of Loved Ones" },
  { "demons", "Demons" },
  { "depictions-of-cruelty", "Depictions of Cruelty" },
  { "determined-protagonist", "Determined Protagonist" },
  { "dishonest-protagonist", "Dishonest Protagonist" },
  { "divorce", "Divorce" },
  { "dragons", "Dragons" },
  { "dreams", "Dreams" },
  { "eidetic-memory", "Eidetic Memory" },
  { "elves", "Elves" },
  { "empires", "Empires" },
  { "enemies-become-lovers", "Enemies Become Lovers" },
  { "european-ambience", "European Ambience" },
  { "evil-gods", "Evil Gods" },
  { "evil-organizations", "Evil Organizations" },
  { "fallen-nobility", "Fallen Nobility" },
  { "familial-love", "Familial Love" },
  { "family", "Family" },
  { "family-conflict", "Family Conflict" },
  { "fast-learner", "Fast Learner" },
  { "female-protagonist", "Female Protagonist" },
  { "found-family", "Found Family" },
  { "friendship", "Friendship" },
  { "futuristic-setting", "Futuristic Setting" },
  { "genius-protagonist", "Genius Protagonist" },
  { "ghosts", "Ghosts" },
  { "godly-powers", "Godly Powers" },
  { "guilds", "Guilds" },
  { "handsome-male-lead", "Handsome Male Lead" },
  { "hard-working-protagonist", "Hard-Working Protagonist" },
  { "harsh-training", "Harsh Training" },
  { "heroes", "Heroes" },
  { "hidden-abilities", "Hidden Abilities" },
  { "hiding-true-abilities", "Hiding True Abilities" },
  { "hiding-true-identity", "Hiding True Identity" },
  { "hunters", "Hunters" },
  { "immortals", "Immortals" },
  { "kingdom-building", "Kingdom Building" },
  { "kingdoms", "Kingdoms" },
  { "knights", "Knights" },
  { "lawyers", "Lawyers" },
  { "leadership", "Leadership" },
  { "loyal-subordinates", "Loyal Subordinates" },
  { "magic", "Magic" },
  { "magic-beasts", "Magic Beasts" },
  { "male-to-female", "Male to Female" },
  { "management", "Management" },
  { "manipulative-characters", "Manipulative Characters" },
  { "marriage", "Marriage" },
  { "master-disciple-relationship", "Master-Disciple Relationship" },
  { "master-servant-relationship", "Master-Servant Relationship" },
  { "medieval", "Medieval" },
  { "mercenaries", "Mercenaries" },
  { "military", "Military" },
  { "modern-day", "Modern Day" },
  { "monster-tamer", "Monster Tamer" },
  { "monsters", "Monsters" },
  { "multiple-identities", "Multiple Identities" },
  { "multiple-pov", "Multiple POV" },
  { "multiple-timelines", "Multiple Timelines" },
  { "murders", "Murders" },
  { "mysterious-past", "Mysterious Past" },
  { "mystery-solving", "Mystery Solving" },
  { "near-death-experience", "Near-Death Experience" },
  { "necromancer", "Necromancer" },
  { "nobles", "Nobles" },
  { "orphans", "Orphans" },
  { "overpowered-protagonist", "Overpowered Protagonist" },
  { "past-plays-a-big-role", "Past Plays a Big Role" },
  { "past-trauma", "Past Trauma" },
  { "pets", "Pets" },
  { "poisons", "Poisons" },
  { "politics", "Politics" },
  { "poor-protagonist", "Poor Protagonist" },
  { "power-struggle", "Power Struggle" },
  { "precognition", "Precognition" },
  { "proactive-protagonist", "Proactive Protagonist" },
  { "regression", "Regression" },
  { "reincarnation", "Reincarnation" },
  { "revenge", "Revenge" },
  { "righteous-protagonist", "Righteous Protagonist" },
  { "romantic-subplot", "Romantic Subplot" },
  { "royalty", "Royalty" },
  { "ruthless-protagonist", "Ruthless Protagonist" },
  { "schemes-and-conspiracies", "Schemes And Conspiracies" },
  { "second-chance", "Second Chance" },
  { "secret-identity", "Secret Identity" },
  { "secret-organizations", "Secret Organizations" },
  { "sect-development", "Sect Development" },
  { "sickly-characters", "Sickly Characters" },
  { "soldiers", "Soldiers" },
  { "spear-wielder", "Spear Wielder" },
  { "special-abilities", "Special Abilities" },
  { "spirits", "Spirits" },
  { "strategic-battles", "Strategic Battles" },
  { "strategist", "Strategist" },
  { "sudden-strength-gain", "Sudden Strength Gain" },
  { "survival-game", "Survival Game" },
  { "sword-and-magic", "Sword And Magic" },
  { "sword-wielder", "Sword Wielder" },
  { "system", "SYSTEM" },
  { "system-administrator", "System Administrator" },
  { "time-loop", "Time Loop" },
  { "time-travel", "Time Travel" },
  { "tragic-past", "Tragic Past" },
  { "transmigration", "Transmigration" },
  { "underestimated-protagonist", "Underestimated Protagonist" },
  { "unique-weapons", "Unique Weapons" },
  { "vampires", "Vampires" },
  { "villainess-noble-girls", "Villainess Noble Girls" },
  { "wars", "Wars" },
  { "weak-protagonist", "Weak Protagonist" },
  { "weak-to-strong", "Weak to Strong" },
  { "witches", "Witches" },
  { "wizards", "Wizards" },
  { "younger-brothers", "Younger Brothers" },
  { "abandoned-children", "Abandoned Children" },
  { "absent-parents", "Absent Parents" },
  { "academy", "Academy" },
  { "academy-instructor", "Academy Instructor" },
  { "accelerated-growth", "Accelerated Growth" },
  { "adultery", "Adultery" },
  { "advanced-technology", "Advanced Technology" },
  { "adventurers", "Adventurers" },
  { "age-regression", "Age Regression" },
  { "agriculture", "Agriculture" },
  { "aliens", "Aliens" },
  { "amnesia", "Amnesia" },
  { "ancient-china", "Ancient China" },
  { "androids", "Androids" },
  { "angels", "Angels" },
  { "apocalypse", "Apocalypse" },
  { "appearance-different-from-actual-age", "Appearance Different from Actual Age" },
  { "arrogant-characters", "Arrogant Characters" },
  { "artifact-crafting", "Artifact Crafting" },
  { "artificial-intelligence", "Artificial Intelligence" },
  { "assassination-attempt", "Assassination Attempt" },
  { "award-winning-work", "Award-winning Work" },
  { "bandits", "Bandits" },
  { "barbarian-protagonist", "Barbarian Protagonist" },
  { "battle-arena", "Battle Arena" },
  { "beast-companions", "Beast Companions" },
  { "beautiful-female-lead", "Beautiful Female Lead" },
  { "betrayal", "Betrayal" },
  { "blacksmith", "Blacksmith" },
  { "blacksmithing", "Blacksmithing" },
  { "bloodlines", "Bloodlines" },
  { "body-double", "Body Double" },
  { "body-modification", "Body Modification" },
  { "body-tempering", "Body Tempering" },
  { "books", "Books" },
  { "boss-subordinate-relationship", "Boss-Subordinate Relationship" },
  { "businessmen", "Businessmen" },
  { "caring-protagonist", "Caring Protagonist" },
  { "cautio", "Cautio" },
  { "cautious-protagonist", "Cautious Protagonist" },
  { "celebrities", "Celebrities" },
  { "character-development", "Character Development" },
  { "chefs", "Chefs" },
  { "child-abuse", "Child Abuse" },
  { "child-protagonist", "Child Protagonist" },
  { "childhood-friends", "Childhood Friends" },
  { "childhood-memories", "Childhood Memories" },
  { "climbing-the-tower", "Climbing the Tower" },
  { "co-workers", "Co-Workers" },
  { "cold-love-interests", "Cold Love Interests" },
  { "cold-protagonist", "Cold Protagonist" },
  { "comedic-undertones", "Comedic Undertones" },
  { "complex-family-relationships", "Complex Family Relationships" },
  { "comrades", "Comrades" },
  { "conditional-power", "Conditional Power" },
  { "confident-protagonist", "Confident Protagonist" },
  { "confinement", "Confinement" },
  { "contract-marriage", "Contract Marriage" },
  { "cooking", "Cooking" },
  { "crafting", "Crafting" },
  { "cults", "Cults" },
  { "curses", "Curses" },
  { "cyberpunk", "Cyberpunk" },
  { "dead-protagonist", "Dead Protagonist" },
  { "debts", "Debts" },
  { "demon-lord", "Demon Lord" },
  { "demonic-cultivation-technique", "Demonic Cultivation Technique" },
  { "dense-protagonist", "Dense Protagonist" },
  { "different-social-status", "Different Social Status" },
  { "discrimination", "Discrimination" },
  { "doctors", "Doctors" },
  { "dolls", "Dolls" },
  { "dungeons", "Dungeons" },
  { "dwarfs", "Dwarfs" },
  { "dwarves", "Dwarves" },
  { "earth-invasion", "Earth Invasion" },
  { "economics", "Economics" },
  { "elemental-magic", "Elemental Magic" },
  { "engineer", "Engineer" },
  { "evil-religions", "Evil Religions" },
  { "evolution", "Evolution" },
  { "exorcism", "Exorcism" },
  { "fairies", "Fairies" },
  { "familiars", "Familiars" },
  { "family-business", "Family Business" },
  { "famous-protagonist", "Famous Protagonist" },
  { "fantasy-creatures", "Fantasy Creatures" },
  { "fantasy-world", "Fantasy World" },
  { "farming", "Farming" },
  { "firearms", "Firearms" },
  { "first-person-narrator", "First-Person Narrator" },
  { "folklore", "Folklore" },
  { "former-hero", "Former Hero" },
  { "former-top-ranked-player", "Former Top-Ranked Player" },
  { "friends-become-enemies", "Friends Become Enemies" },
  { "game-elements", "Game Elements" },
  { "game-knowledge", "Game Knowledge" },
  { "game-ranking-system", "Game Ranking System" },
  { "gamers", "Gamers" },
  { "gate-to-another-world", "Gate to Another World" },
  { "gender-bender", "Gender Bender" },
  { "gender-role-reversal", "Gender Role Reversal" },
  { "goblins", "Goblins" },
  { "gods", "Gods" },
  { "golems", "Golems" },
  { "gore", "Gore" },
  { "grinding", "Grinding" },
  { "hated-protagonist", "Hated Protagonist" },
  { "healers", "Healers" },
  { "heartwarming", "Heartwarming" },
  { "helpful-protagonist", "Helpful Protagonist" },
  { "hero", "hero" },
  { "hidden-identity", "Hidden Identity" },
  { "hospital", "Hospital" },
  { "human-experimentation", "Human Experimentation" },
  { "human-weapon", "Human Weapon" },
  { "humanoid-protagonist", "Humanoid Protagonist" },
  { "illegitimate-children", "Illegitimate Children" },
  { "industrialization", "Industrialization" },
  { "interdimensional-travel", "Interdimensional Travel" },
  { "investigations", "Investigations" },
  { "ipus-protagonist", "ipus Protagonist" },
  { "kidnappings", "Kidnappings" },
  { "labyrinths", "Labyrinths" },
  { "lack-of-common-sense", "Lack of Common Sense" },
  { "lazy-protagonist", "Lazy Protagonist" },
  { "level-system", "Level System" },
  { "light-comedy", "Light Comedy" },
  { "limited-lifespan", "Limited Lifespan" },
  { "livestreaming", "Livestreaming" },
  { "living-abroad", "Living Abroad" },
  { "long-separations", "Long Separations" },
  { "loyal-subordinates-magic", "Loyal Subordinates Magic" },
  { "mages", "Mages" },
  { "magic-academy", "Magic Academy" },
  { "magic-formations", "Magic Formations" },
  { "magic-research", "Magic Research" },
  { "magic-weapons", "Magic Weapons" },
  { "magical-girls", "Magical Girls" },
  { "magical-technology", "Magical Technology" },
  { "male-protagonist", "Male Protagonist" },
  { "male-protagonists", "Male Protagonists" },
  { "mastermind-protagonist", "Mastermind Protagonist" },
  { "mature-protagonist", "Mature Protagonist" },
  { "medical-knowledge", "Medical Knowledge" },
  { "mistaken-identity", "Mistaken Identity" },
  { "misunderstandings", "Misunderstandings" },
  { "mmorpg", "MMORPG" },
  { "modern-fantasy", "Modern Fantasy" },
  { "modern-knowledge", "Modern Knowledge" },
  { "money-grubber", "Money Grubber" },
  { "multiple-abilities", "Multiple Abilities" },
  { "multiple-races", "Multiple Races" },
  { "music", "Music" },
  { "mutated-creatures", "Mutated Creatures" },
  { "mutations", "Mutations" },
  { "mysterious-family-background", "Mysterious Family Background" },
  { "mythical-beasts", "Mythical Beasts" },
  { "naive-protagonist", "Naive Protagonist" },
  { "nanotechnology", "Nanotechnology" },
  { "non-human-characters", "Non-human Characters" },
  { "non-humanoid-protagonist", "Non-humanoid Protagonist" },
  { "novel-possession", "Novel Possession" },
  { "orcs", "Orcs" },
  { "outer-space", "Outer Space" },
  { "overprotective-family", "Overprotective Family" },
  { "parallel-worlds", "Parallel Worlds" },
  { "past-life-memories", "Past Life Memories" },
  { "pirates", "Pirates" },
  { "playful-protagonist", "Playful Protagonist" },
  { "political-intrigue", "Political Intrigue" },
  { "poor-to-rich", "Poor to Rich" },
  { "possession", "Possession" },
  { "possessive-male-lead", "Possessive Male Lead" },
  { "post-apocalyptic", "Post-apocalyptic" },
  { "pragmatic-protagonist", "Pragmatic Protagonist" },
  { "pregnancy", "Pregnancy" },
  { "previous-life-talent", "Previous Life Talent" },
  { "princes", "Princes" },
  { "protagonist-hides-his-past", "Protagonist Hides His Past" },
  { "protagonist-knows-the-plot", "Protagonist Knows the Plot" },
  { "protagonist-strong-from-start", "Protagonist Strong from Start" },
  { "protagonist-strong-from-the-start", "Protagonist Strong from the Start" },
  { "psychic-powers", "Psychic Powers" },
  { "puppets", "Puppets" },
  { "racism", "Racism" },
  { "reincarnated-as-a-monster", "Reincarnated as a Monster" },
  { "reincarnated-in-another-world", "Reincarnated in Another World" },
  { "reincarnated-into-a-game-world", "Reincarnated into a Game World" },
  { "reincarnated-into-another-world", "Reincarnated into Another World" },
  { "relationships", "Relationships" },
  { "religions", "Religions" },
  { "resurrection", "Resurrection" },
  { "returning-from-another-world", "Returning from Another World" },
  { "salaryman", "Salaryman" },
  { "saving-the-world", "Saving the World" },
  { "school-life", "School Life" },
  { "sealed-power", "Sealed Power" },
  { "secret-techniques", "Secret Techniques" },
  { "secretive-protagonist", "Secretive Protagonist" },
  { "seeing-things-other-humans-cant", "Seeing Things Other Humans Can't" },
  { "sentient-objects", "Sentient Objects" },
  { "seven-deadly-sins", "Seven Deadly Sins" },
  { "shapeshifters", "Shapeshifters" },
  { "showbiz", "Showbiz" },
  { "sibling-rivalry", "Sibling Rivalry" },
  { "siblings-care", "Sibling's Care" },
  { "siblings", "Siblings" },
  { "singers", "Singers" },
  { "skill-assimilation", "Skill Assimilation" },
  { "skill-books", "Skill Books" },
  { "skill-creation", "Skill Creation" },
  { "slow-romance", "Slow Romance" },
  { "slow-burn-romance", "Slow-Burn Romance" },
  { "spatial-manipulation", "Spatial Manipulation" },
  { "spies", "Spies" },
  { "spirit-users", "Spirit Users" },
  { "stoic-characters", "Stoic Characters" },
  { "strength-based-social-hierarchy", "Strength-based Social Hierarchy" },
  { "strong-female-lead", "Strong Female Lead" },
  { "strong-to-stronger", "Strong to Stronger" },
  { "summoned-hero", "Summoned Hero" },
  { "summoning-magic", "Summoning Magic" },
  { "survival", "Survival" },
  { "swordsman", "Swordsman" },
  { "swordsmanship", "Swordsmanship" },
  { "sworn-brothers", "Sworn Brothers" },
  { "teachers", "Teachers" },
  { "teamwork", "Teamwork" },
  { "technological-gap", "Technological Gap" },
  { "territory-management", "Territory Management" },
  { "time-manipulation", "Time Manipulation" },
  { "tower-climbing", "Tower Climbing" },
  { "towers", "Towers" },
  { "transported-into-a-game-world", "Transported into a Game World" },
  { "transported-into-another-world", "Transported into Another World" },
  { "transported-to-another-world", "Transported to Another World" },
  { "traumatized-male-lead", "Traumatized Male Lead" },
  { "treasure-hunting", "Treasure Hunting" },
  { "twins", "Twins" },
  { "undead", "Undead" },
  { "undercover-protagonist", "Undercover Protagonist" },
  { "unique-cultivation-technique", "Unique Cultivation Technique" },
  { "unique-weapon", "Unique Weapon" },
  { "university", "University" },
  { "unreliable-narrator", "Unreliable Narrator" },
  { "unrequited-love-%c2%b7-secrets", "Unrequited Love \194\183 Secrets" },
  { "urban-fantasy", "Urban Fantasy" },
  { "villain-protagonist", "Villain Protagonist" },
  { "virtual-reality", "Virtual Reality" },
  { "weak-to-strong-worldbuilding", "Weak-to-Strong Worldbuilding" },
  { "world-building", "World Building" },
  { "world-exploration", "World Exploration" },
  { "yandere", "Yandere" },
  { "yuri", "Yuri" },
  { "zombies", "Zombies" },
}

-- ----------------------------------------------------------------------------
-- Small helpers
-- ----------------------------------------------------------------------------
local function origin()
  local b = baseUrl
  if type(b) ~= "string" or b == "" then b = "https://azurechronicles.com" end
  local o = LIB("urls").origin(b)
  if not o then return "" end
  return (o:gsub("/+$", ""))
end

local function trim(s)
  if s == nil then return "" end
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- The host hands single values as strings and multi values as arrays; keys it
-- does not know (like _query or sort_ascending) arrive as arrays. Accept both.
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

local function options_from_pairs(list)
  local out = {}
  for i = 1, #list do out[i] = { value = list[i][1], label = list[i][2] } end
  return out
end

local function enc(s)
  return LIB("catalog").urlEncode(tostring(s))
end

local function slugify(s)
  s = tostring(s):lower()
  s = s:gsub("[^%w]+", "-")
  s = s:gsub("^%-+", "")
  s = s:gsub("%-+$", "")
  return s
end

-- Tags are sent as slugs. The filter UI stores the slug for a suggestion but the
-- raw text for a custom entry, so both a known label and a free text are mapped.
local tagIndex = nil

local function canonical_tag(v)
  if tagIndex == nil then
    tagIndex = {}
    for i = 1, #TAGS do
      tagIndex[TAGS[i][1]:lower()] = TAGS[i][1]
      tagIndex[TAGS[i][2]:lower()] = TAGS[i][1]
    end
  end
  local raw = trim(v)
  raw = raw:gsub("^#%s*", "")
  if raw == "" then return nil end
  local known = tagIndex[raw:lower()]
  if known then return known end
  local slug = slugify(raw)
  if slug == "" then return nil end
  return slug
end

-- ----------------------------------------------------------------------------
-- Dates. The site prints chapter dates as M/D/YYYY (US) or as a relative time
-- ("3h ago", "2d ago"). The host wants `uploaded` as epoch milliseconds.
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

local UNIT_MS = {
  { "mo", 2592000000 }, { "m", 60000 }, { "s", 1000 }, { "h", 3600000 },
  { "d", 86400000 }, { "w", 604800000 }, { "y", 31536000000 },
}

local function parse_when(s)
  if type(s) ~= "string" then return nil end
  s = trim(s):lower()
  if s == "" then return nil end
  local mo, d, y = s:match("^(%d+)/(%d+)/(%d%d%d%d)$")
  if mo then
    mo, d, y = tonumber(mo), tonumber(d), tonumber(y)
    if mo < 1 or mo > 12 or d < 1 or d > 31 then return nil end
    return days_from_civil(y, mo, d) * 86400000
  end
  local now = os.time() * 1000
  if s == "new" or s == "just now" or s == "now" then return now end
  local n, unit = s:match("^(%d+)%s*(%a+)%s+ago$")
  if n then
    for i = 1, #UNIT_MS do
      if unit:sub(1, #UNIT_MS[i][1]) == UNIT_MS[i][1] then
        return now - tonumber(n) * UNIT_MS[i][2]
      end
    end
  end
  return nil
end

local function date_in(text)
  if type(text) ~= "string" then return nil end
  return text:match("(%d%d%d%d%-%d%d%-%d%d)")
end

-- ----------------------------------------------------------------------------
-- HTML helpers
-- ----------------------------------------------------------------------------
-- Picks a mid-size image from a srcset (smallest candidate of at least 300px,
-- else the widest), falling back to src.
local function pick_cover(img)
  if not img then return nil end
  local srcset = html_attr(img, "srcset")
  if type(srcset) == "string" and srcset ~= "" then
    local best, bestW = nil, nil
    for u, w in srcset:gmatch("(%S+)%s+(%d+)w") do
      w = tonumber(w)
      if best == nil then
        best, bestW = u, w
      elseif bestW < 300 and w > bestW then
        best, bestW = u, w
      elseif bestW >= 300 and w >= 300 and w < bestW then
        best, bestW = u, w
      end
    end
    if best then return best end
  end
  local src = html_attr(img, "src")
  if type(src) == "string" and src ~= "" then return src end
  return nil
end

local function cover_from_style(style)
  if type(style) ~= "string" then return nil end
  return style:match("url%(%s*['\"]?([^'\"%)]+)")
end

-- Series archive and search results.
local function archive_items(html)
  local items = {}
  local cards = html_select(html, "article.ac-grid2-card")
  for i = 1, #cards do
    local card = cards[i]
    local link = html_select_first(card, "a.ac-grid2-cover-link")
    local href = link and html_attr(link, "href") or ""
    if href ~= "" then
      href = absUrl(href)
      local heading = html_select_first(card, "h3.ac-grid2-title")
      local title = heading and trim(heading.text) or ""
      if title == "" and link then title = trim(html_attr(link, "title")) end
      if title ~= "" then
        local item = { title = title, url = href }
        local cover = pick_cover(html_select_first(card, "img.ac-grid2-cover-img"))
        if cover then item.cover = absUrl(cover) end
        items[#items + 1] = item
      end
    end
  end
  return items
end

-- Latest-chapters feed (one card per novel, newest activity first).
local function latest_items(html)
  local items = {}
  local cards = html_select(html, "div.hc-card")
  for i = 1, #cards do
    local card = cards[i]
    local link = html_select_first(card, "a.hc-card-cover")
    local href = link and html_attr(link, "href") or ""
    if href ~= "" then
      href = absUrl(href)
      local heading = html_select_first(card, "h3.hc-card-title")
      local title = heading and trim(heading.text) or ""
      if title == "" and link then title = trim(html_attr(link, "title")) end
      if title ~= "" then
        local item = { title = title, url = href }
        local cover = cover_from_style(html_attr(link, "style"))
        if cover then item.cover = absUrl(cover) end
        items[#items + 1] = item
      end
    end
  end
  return items
end

local function has_next_page(html)
  return html_select_first(html, "nav.ac-latest-pagination a.next") ~= nil
    or html_select_first(html, "a.next.page-numbers") ~= nil
end

-- ----------------------------------------------------------------------------
-- Catalog / search / filters
-- ----------------------------------------------------------------------------
local function add(q, key, value)
  if value ~= nil and value ~= "" then
    q[#q + 1] = key .. "=" .. enc(value)
  end
end

local function page_path(base, page)
  if page > 1 then return base .. "page/" .. string.format("%d", page) .. "/" end
  return base
end

-- p: { latest, query, type, status, sort, genres[], tags[] }
local function run_catalog(index, p)
  local page = LIB("catalog").nextIndex(tonumber(index) or 0)
  if page < 1 then page = 1 end

  local url
  if p.latest then
    url = origin() .. page_path("/latest/", page)
  else
    local q = {}
    add(q, "q", p.query)
    add(q, "type", p.type)
    add(q, "status", p.status)
    if p.sort and p.sort ~= "latest" and p.sort ~= "newest" then add(q, "sort", p.sort) end
    for i = 1, #(p.genres or {}) do add(q, "genre%5B%5D", p.genres[i]) end
    for i = 1, #(p.tags or {}) do add(q, "tag%5B%5D", p.tags[i]) end
    url = origin() .. page_path("/series/", page)
    if #q > 0 then url = url .. "?" .. table.concat(q, "&") end
  end

  local r = http_get(url)
  -- WordPress answers 404 for a page number past the last one.
  if r and r.code == 404 and page > 1 then return { items = {}, hasNext = false } end
  if not r or not r.success then
    error("Azure Chronicles: request failed (" .. tostring(r and r.code or "no response") .. ") " .. url, 0)
  end

  local html = r.body or ""
  local items
  if p.latest then items = latest_items(html) else items = archive_items(html) end
  return { items = items, hasNext = has_next_page(html) }
end

local function read_filters(f)
  local p = {}
  if type(f) ~= "table" then return p end
  p.query = one(f["_query"])

  local sort = one(f["sort"])
  p.sort = (sort and VALID_SORT[sort]) and sort or "latest"

  local kind = one(f["type"])
  if kind and VALID_TYPE[kind] then p.type = kind end
  local status = one(f["status"])
  if status and VALID_STATUS[status] then p.status = status end

  p.genres = {}
  local genres = many(f["genres_included"])
  for i = 1, #genres do
    local slug = genres[i]:lower()
    if slug:match("^[%w%-]+$") then p.genres[#p.genres + 1] = slug end
  end
  p.tags = {}
  local tags = many(f["tags_included"])
  for i = 1, #tags do
    local slug = canonical_tag(tags[i])
    if slug then p.tags[#p.tags + 1] = slug end
  end

  -- "Latest updates" is a separate feed that cannot be filtered or searched;
  -- with any other filter the archive's own default order (newest) is used.
  local filtered = p.query or p.type or p.status or #p.genres > 0 or #p.tags > 0
  p.latest = (p.sort == "latest") and not filtered
  return p
end

function getCatalogList(index)
  return run_catalog(index, { latest = true })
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
      key = "sort", type = "select", label = "Sort by", defaultValue = "latest",
      options = {
        { value = "latest", label = "Latest updates (no filters)" },
        { value = "newest", label = "Newest" },
        { value = "rating", label = "Top rated" },
        { value = "views", label = "Most viewed" },
        { value = "oldest", label = "Oldest" },
        { value = "title", label = "Title (A-Z)" },
        { value = "chapters", label = "Most chapters" },
      },
    },
    {
      key = "type", type = "select", label = "Type",
      options = {
        { value = "", label = "All" },
        { value = "novel", label = "Novel" },
        { value = "light-novel", label = "Light novel" },
      },
    },
    {
      key = "status", type = "select", label = "Status",
      options = {
        { value = "", label = "All" },
        { value = "ongoing", label = "Ongoing" },
        { value = "completed", label = "Completed" },
      },
    },
    { key = "genres", type = "checkbox", label = "Genres (any of)", options = options_from_pairs(GENRES) },
    { key = "tags", type = "tag_input", label = "Tags (any of)", options = options_from_pairs(TAGS) },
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
-- Settings: what to do with locked (paid) chapters in the chapter list.
-- ----------------------------------------------------------------------------
local function locked_mode()
  local v = get_preference(LOCK_PREF)
  if v == "show" or v == "hide" then return v end
  return "mark"
end

function getSettingsSchema()
  return {
    {
      key = LOCK_PREF, type = "select",
      label = "Locked (paid) chapters - applies on next refresh",
      current = locked_mode(),
      options = {
        { value = "mark", label = "Show with a lock icon" },
        { value = "show", label = "Show like any other chapter" },
        { value = "hide", label = "Hide them" },
      },
    },
  }
end

-- ----------------------------------------------------------------------------
-- Novel page (parsed once, then served from a small cache). The host reads a
-- book field by field and the page is ~500 KB, so parsing it per getter would
-- be wasteful.
-- ----------------------------------------------------------------------------
local novelCache = {}
local novelCacheSize = 0

local function slug_of(url)
  if type(url) ~= "string" then return nil end
  local s = url:match("/novel/([^/%?#]+)")
  if s and s ~= "" then return s end
  return nil
end

local function chapter_number(url)
  local n = type(url) == "string" and url:match("/chapter%-(%d+)") or nil
  return n and tonumber(n) or nil
end

local function chip(html, key)
  local el = html_select_first(html, "#ac-meta-" .. key .. " .ac-meta-chip")
  if not el then return nil end
  local t = trim(el.text)
  if t == "" then return nil end
  return t
end

local function unique_texts(html, selector, strip_hash)
  local out, seen = {}, {}
  local els = html_select(html, selector)
  for i = 1, #els do
    local t = trim(els[i].text)
    if strip_hash then t = trim((t:gsub("^#", ""))) end
    if t ~= "" and not seen[t] then
      seen[t] = true
      out[#out + 1] = t
    end
  end
  return out
end

-- Rows of the chapter list (page 1 inside the novel page, or an AJAX fragment).
local function parse_rows(rows, out)
  for i = 1, #rows do
    local a = html_select_first(rows[i], "a.chapter-el")
    local href = a and html_attr(a, "href") or ""
    if href ~= "" then
      href = absUrl(href)
      local spans = html_select(a, "span")
      local title = spans[1] and trim(spans[1].text) or ""
      if title == "" then title = trim(html_attr(a, "data-ac-chapter-label")) end
      local when = trim(html_attr(a, "data-ac-chapter-date"))
      if when == "" and #spans > 1 then when = trim(spans[#spans].text) end
      out[#out + 1] = {
        url = href,
        title = title,
        locked = (html_attr(a, "data-ac-locked") == "1"),
        when = when,
      }
    end
  end
  return out
end

local function parse_novel(html)
  local info = {}
  local h1 = html_select_first(html, "h1")
  info.title = h1 and trim(h1.text) or nil
  if info.title == "" then info.title = nil end

  local og = html_select_first(html, 'meta[property="og:image"]')
  local cover = og and trim(html_attr(og, "content")) or ""
  if cover ~= "" then info.cover = absUrl(cover) end

  local syn = html_select_first(html, "#synopsis-content")
  local synopsis = syn and trim(html_text(syn) or "") or ""
  if synopsis ~= "" then info.synopsis = synopsis end

  info.genres = LIB("meta").collectGenres(html_select(html, "#ac-genres-row a"))
  info.tags = unique_texts(html, "#ac-tags-row a", true)

  info.status = LIB("meta").status(chip(html, "status"))
  info.kind = chip(html, "type")
  info.translator = chip(html, "translator")
  info.origin = chip(html, "origin")
  info.year = chip(html, "release-year")
  info.views = chip(html, "views")
  local total = chip(html, "chapters")
  info.total = total and tonumber((total:gsub(",", ""))) or nil

  -- "4.0 / 5": the site's own text is kept as is (no float formatting, which
  -- differs between Lua engines); "0 / 5" means nobody rated it yet.
  local rating = chip(html, "rating")
  if rating then
    local num = rating:match("^(%d+%.?%d*)")
    if num then num = num:gsub("%.$", "") end
    local value = num and tonumber(num)
    if value and value > 0 then info.rating = num end
  end

  local updated = html_select_first(html, "#ac-meta-updated")
  info.updated = updated and date_in(updated.text) or nil
  local created = html_select_first(html, "#ac-meta-created")
  info.created = created and date_in(created.text) or nil

  -- Identifiers the chapter pager needs.
  local rating_box = html_select_first(html, "#ac-inline-rating")
  local id = rating_box and trim(html_attr(rating_box, "data-id")) or ""
  if id == "" then
    local modal = html_select_first(html, "#ac-tl-modal")
    id = modal and trim(html_attr(modal, "data-post-id")) or ""
  end
  if id == "" then id = html:match("fd%.append%('novel_id', '(%d+)'%)") or "" end
  if id ~= "" then info.novel_id = id end
  info.nonce = html:match("nonce:%s*'(%w+)'") or html:match("var%s+nonce%s*=%s*'(%w+)'")

  info.rows = parse_rows(html_select(html, "#chapters .chapter-row"), {})
  local label = html_select_first(html, "#ac-chapter-page-label")
  local pages = label and tonumber(label.text:match("/%s*(%d+)")) or nil
  if not pages and info.total and #info.rows > 0 then
    pages = math.ceil(info.total / #info.rows)
  end
  info.max_pages = pages or 1
  return info
end

-- Fetches and parses the novel page directly (no cache read or write).
local function fetch_novel(url)
  local slug = slug_of(url)
  if not slug then return nil, "not an Azure Chronicles novel URL: " .. tostring(url) end
  local page_url = origin() .. "/novel/" .. slug .. "/"
  local r = http_get(page_url)
  if not r or not r.success then
    return nil, "request failed (" .. tostring(r and r.code or "no response") .. ") " .. page_url
  end
  local info = parse_novel(r.body or "")
  if not info.title then return nil, "novel page not recognised: " .. page_url end
  return info
end

-- Returns a cache entry { at, slug, url, info } or nil plus an error message.
local function load_novel(url, fresh)
  local slug = slug_of(url)
  if not slug then return nil, "not an Azure Chronicles novel URL: " .. tostring(url) end
  local hit = novelCache[slug]
  if hit and not fresh and (os.time() - hit.at) < NOVEL_TTL then return hit end

  local info, err = fetch_novel(url)
  if not info then return nil, err end
  local page_url = origin() .. "/novel/" .. slug .. "/"

  if novelCache[slug] == nil then
    if novelCacheSize >= MAX_CACHED_NOVELS then
      novelCache = {}
      novelCacheSize = 0
    end
    novelCacheSize = novelCacheSize + 1
  end
  local entry = { at = os.time(), slug = slug, url = page_url, info = info }
  novelCache[slug] = entry
  return entry
end

local function need_novel(url, fresh)
  local entry, err = load_novel(url, fresh)
  if not entry then error("Azure Chronicles: " .. tostring(err), 0) end
  return entry
end

-- ----------------------------------------------------------------------------
-- Book details
-- ----------------------------------------------------------------------------
function getBookTitle(url)
  return need_novel(url).info.title
end

function getBookCoverImageUrl(url)
  return need_novel(url).info.cover
end

function getBookDescription(url)
  return need_novel(url).info.synopsis
end

function getBookGenres(url)
  return need_novel(url).info.genres
end

function getBookRating(url)
  return need_novel(url).info.rating
end

function getBookStatus(url)
  return need_novel(url).info.status
end

function getBookLastUpdate(url)
  return need_novel(url).info.updated
end

-- The site does not publish the original author, only the translator (extras).
function getBookAuthor(url)
  return nil
end

function getBookExtras(url)
  local info = need_novel(url).info
  local x = {}
  if info.kind then x["Type"] = info.kind end
  if info.translator then x["Translator"] = info.translator end
  if info.origin then x["Origin"] = info.origin end
  if info.year then x["Release year"] = info.year end
  if info.total then x["Chapters"] = string.format("%d", info.total) end
  if info.views then x["Views"] = info.views end
  if info.created then x["Added"] = info.created end
  if #info.tags > 0 then x["Tags"] = table.concat(info.tags, ", ") end
  return x
end

-- ----------------------------------------------------------------------------
-- Chapters
-- ----------------------------------------------------------------------------
-- Pages after the first come from admin-ajax. The reply is JSON:
-- { success, data = { html, page, max_pages, total } }.
local function fetch_chapter_page(entry, page, order)
  local info = entry.info
  local body = "action=ac_novel_chapter_page"
    .. "&nonce=" .. enc(info.nonce)
    .. "&novel_id=" .. enc(info.novel_id)
    .. "&chapter_page=" .. string.format("%d", page)
    .. "&order=" .. order .. "&search="
  local r = http_post(origin() .. "/wp-admin/admin-ajax.php", body, {
    headers = {
      ["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8",
      ["Accept"] = "application/json, text/javascript, */*; q=0.01",
      ["X-Requested-With"] = "XMLHttpRequest",
      ["Origin"] = origin(),
      ["Referer"] = entry.url,
    },
  })
  if not r or not r.success then
    error("Azure Chronicles: chapter list request failed (" .. tostring(r and r.code or "no response")
      .. ") page " .. tostring(page), 0)
  end
  local data = json_parse(r.body or "")
  if type(data) ~= "table" or data.success ~= true or type(data.data) ~= "table"
      or type(data.data.html) ~= "string" then
    error("Azure Chronicles: unexpected chapter list reply on page " .. tostring(page), 0)
  end
  local rows = parse_rows(html_select(data.data.html, ".chapter-row"), {})
  return rows, tonumber(data.data.max_pages)
end

-- "ASC" when the chapter numbers of a page grow, else "DESC" (what the site
-- shows by default). The pager is asked for the same order as page 1, so the
-- pages always join up, whichever default the site uses.
local function direction_of(rows)
  if #rows > 1 then
    local first, last = chapter_number(rows[1].url), chapter_number(rows[#rows].url)
    if first and last and first < last then return "ASC" end
  end
  return "DESC"
end

function getChapterList(url)
  local entry = need_novel(url)
  local info = entry.info
  local mode = locked_mode()

  local all = {}
  for i = 1, #info.rows do all[#all + 1] = info.rows[i] end
  local order = direction_of(info.rows)

  local pages = info.max_pages or 1
  if pages > 1 and (not info.nonce or not info.novel_id) then
    error("Azure Chronicles: could not read the chapter list tokens from the novel page", 0)
  end
  local page = 2
  while page <= pages and page <= MAX_CHAPTER_PAGES do
    local rows, max_pages = fetch_chapter_page(entry, page, order)
    if #rows == 0 then break end
    for i = 1, #rows do all[#all + 1] = rows[i] end
    if max_pages and max_pages > pages then pages = max_pages end
    page = page + 1
  end

  -- The site lists newest first; the host expects chapter 1 first and never
  -- reorders, so flip it (decided from the page itself, not assumed).
  local reverse = (order == "DESC")

  local out = {}
  for i = 1, #all do
    local row = all[reverse and (#all - i + 1) or i]
    if not (row.locked and mode == "hide") then
      local title = row.title
      if title == "" then title = "Chapter " .. string.format("%d", chapter_number(row.url) or i) end
      if row.locked and mode == "mark" then title = LOCK_ICON .. " " .. title end
      local chapter = { title = title, url = row.url }
      local uploaded = parse_when(row.when)
      if uploaded then chapter.uploaded = uploaded end
      out[#out + 1] = chapter
    end
  end
  return out
end

-- Cheap change detection. It reads only the novel page, so it never needs the
-- chapter pager. It also changes when paid chapters on the first page become
-- free, and when the locked-chapters setting changes (the list depends on it).
function getChapterListHash(url)
  local info = fetch_novel(url)
  if not info then return nil end
  local locked = 0
  for i = 1, #info.rows do
    if info.rows[i].locked then locked = locked + 1 end
  end
  local newest = info.rows[1] and chapter_number(info.rows[1].url) or nil
  return table.concat({
    info.total and string.format("%d", info.total) or "?",
    info.updated or "",
    newest and string.format("%d", newest) or "",
    string.format("%d", locked),
    locked_mode(),
  }, "|")
end

-- ----------------------------------------------------------------------------
-- Chapter text. The host downloads the chapter page and passes its HTML here.
-- ----------------------------------------------------------------------------
-- The free chapter page carries these flags set to false/true; a locked page
-- is expected to flip them (inferred from the site's own scripts, not seen).
local function looks_locked(html)
  if type(html) ~= "string" then return false end
  return html:find("requiredPage%s*=%s*true") ~= nil
    or html:find("releaseLocked%s*=%s*true") ~= nil
    or html:find('"isAccessibleForFree"%s*:%s*false') ~= nil
end

function getChapterText(html, url)
  local prose = html_select_first(html, "#ac-chapter-prose")
  local text = ""
  if prose then text = trim(html_text(prose) or "") end
  local locked = looks_locked(html)

  if locked or text == "" then
    local why
    if locked then
      why = "This chapter is locked on Azure Chronicles (it costs coins or is not free yet). "
        .. "Open it in the in-app browser to log in or unlock it, then come back and try again."
    else
      why = "The chapter text was not found. It may be locked, or the site layout changed. "
        .. "You can open the chapter in the in-app browser to check."
    end
    show_error("Azure Chronicles", why, url)
    return nil
  end
  return text
end
