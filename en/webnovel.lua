-- ── Metadata ──────────────────────────────────────────────────────────────────
-- WebNovel: novels and fanfics in one source with two modes (novel / fanfic),
-- a simple one-tag search and an advanced search with 660 tags
-- (include/exclude). Book pages are fetched directly without a plugin-side
-- cache, so library refresh always sees fresh details.
-- List/search failures return an empty page so the app shows its own network
-- error; book/chapter failures log an error and return nil or an empty text.
id           = "webnovel"
name         = "WebNovel"
version      = "2.0.3"
baseUrl      = "https://www.webnovel.com/"
language     = "en"
icon         = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/webnovel.png"

function getUserAgentPreset()
  return "Chrome Desktop"
end

-- Mode (novel / fanfic) can be changed from OUTSIDE and INSIDE the catalog.
-- Both paths write the same preference ("webnovel_mode"), so they always stay
-- in sync:
--   * Outside: source settings -> "Mode" (getSettingsSchema; two options).
--   * Inside : "Mode" filter of the catalog filter panel; getCatalogFiltered
--              receives it, uses it and saves it with set_preference.
-- The mode controls the initial catalog, search, filters and consulted API.
-- Book details, chapter list and chapter text are identical in both modes.
--
-- Per mode:
--   * Without tags -> go/pcm/category/categoryAjax (fallback: HTML listing pages)
--   * With tags    -> go/pcm/search/get-search-list (fallback only in novel:
--                     /tags/{tag}-novel)
--   * Tags come from go/pcm/search/get-tag-list: 336 fandom + 324 setting/
--     plot/character/tone (categoryType=4). Novel tags (categoryType=1, 253)
--     are a subset of those 324, plus Isekai, Smut and Ecchi (which live in
--     the fandom list).
--
-- Advanced novel search (m.webnovel.com/search/advancedTags?from=novel), per
-- the user's Network captures. /search/advancedResult is a Next.js app that
-- renders everything with JS (HTML is just a shell), so the plugin uses the
-- JSON API instead of HTML:
--   page: /search/advancedResult?sex=&categoryType=1&tagId=&negTagId=&t=&bookStatus=
--         &orderBy=&newChapterTime=0&pageIndex=&chapterNum=
--   API : /go/pcm/search/get-search-list?_csrfToken=&sex=&categoryType=1&tagId=&negTagId=
--         &pageIndex= (+ bookStatus / orderBy / chapterNum when selected)
--   sex        1 = "More Fantasy" (male) · 2 = "More Romance" (female)
--   bookStatus 0 = All · 1 = Ongoing · 2 = Complete
--   orderBy    1 = Popular · 2 = Collection · 3 = Time updates
--   chapterNum (absent = all) 1 = under 300 · 2 = 300–1000 · 3 = over 1000
--   tagId / negTagId: included / excluded tag IDs, comma-separated.
--
-- Simple tag search: one tag from the site's tag pages (getTagBookList):
--   /go/pcm/seo/getTagBookList?type=&order=&pageIndex=&tagName=
--   type 1 = novels · 4 = fanfics; order 1 = Popular · 2 = Last update ·
--   3 = Collection; tagName is the lowercase tag name, spaces as %20.
--   The tag page supports one tag: if the field has several, the last one
--   added is used. Without a tag, the general catalog is shown with the same
--   sort order.
--
-- Watch out when installing: "Import Lua" rewrites the `id = "..."` line with
-- a generated local id, so preference keys are fixed strings that do NOT
-- depend on `id`.

-- ── Constants ─────────────────────────────────────────────────────────────────

local WWW_BASE = "https://www.webnovel.com/"
-- Advanced search API (get-tag-list / get-search-list) and mobile pages live
-- on the m. host, same as in the fanfic source.
local M_BASE = "https://m.webnovel.com/"

-- Mode preference (SharedPreferences "lua_preferences"): "novel" or "fanfic".
local PREF_MODE = "webnovel_mode"

-- Tag search type: "advanced" (default: get-search-list, multiple tags,
-- include/exclude) or "simple" (one tag, using the site's tag pages).
-- Fixed key for the same reason as PREF_MODE.
local PREF_SEARCH = "webnovel_search_type"

-- Site categoryType in all APIs: 1 = novels, 4 = fanfics.
local CATEGORY_TYPE = { novel = "1", fanfic = "4" }

-- Current mode. Written by the source setting (outside) and the "Mode"
-- filter (inside). Missing or unknown value means "novel".
local function getMode()
  if get_preference(PREF_MODE) == "fanfic" then return "fanfic" end
  return "novel"
end

-- Tag search type. Written ONLY by the source setting (outside). Missing or
-- unknown value means "advanced", so updating the plugin changes nothing.
local function getSearchType()
  if get_preference(PREF_SEARCH) == "simple" then return "simple" end
  return "advanced"
end

-- "orderBy": each API has its own numbering (confirmed in the fanfic source).
--   categoryAjax    (without tags): 1=Popular 2=Recommended 3=Most collections 4=Rating 5=Time updated
--   get-search-list (with tags)   : 1=Popular 2=Most collections 3=Time updated
--   getTagBookList  (simple)      : 1=Popular 2=Last update 3=Collection
-- The "sort" filter stores a neutral key and each API translates it with its table.
local CATEGORY_ORDER = { popular = "1", recommended = "2", collections = "3", rating = "4", updated = "5" }
local SEARCH_ORDER   = { popular = "1", collections = "2", updated = "3" }
local TAGLIST_ORDER  = { popular = "1", updated = "2", collections = "3" }
-- Novel v1.1 stored the order as a number ("1".."5", categoryAjax numbering).
local LEGACY_SORT = { ["1"] = "popular", ["2"] = "recommended", ["3"] = "collections", ["4"] = "rating", ["5"] = "updated" }

-- A full page returns 20 books (some HTML views, 12). Fewer than FULL_PAGE
-- results is treated as the last page.
local FULL_PAGE = 10

-- The site's advanced search seems to accept at most 5 included and 5 excluded
-- tags (in the user's example, 7 selected included tags became 5 tagIds in the
-- URL). All selected tags are sent; only if the API rejects them is it retried
-- with the first 5 of each list.
local MAX_TAGS = 5

-- Genres of the HTML pages /stories/novel-{genre}-{audience} (novel mode, no tags).
local MALE_GENRES = {
  { "action", "Action" }, { "acg", "ACG" }, { "eastern", "Eastern" }, { "fantasy", "Fantasy" },
  { "games", "Games" }, { "history", "History" }, { "horror", "Horror" }, { "realistic", "Realistic" },
  { "scifi", "Sci-fi" }, { "sports", "Sports" }, { "urban", "Urban" }, { "war", "War" },
}
local FEMALE_GENRES = {
  { "fantasy", "Fantasy" }, { "general", "General" }, { "history", "History" }, { "lgbt", "LGBT+" },
  { "scifi", "Sci-fi" }, { "teen", "Teen" }, { "urban", "Urban" },
}

-- Fanfic subcategories: categoryId from categoryAjax (fanfic mode, no tags).
local FANFIC_CATEGORIES = {
  { "81006", "Anime & Comics" }, { "81005", "Video Games" }, { "81002", "Celebrities" },
  { "81003", "Music & Bands" }, { "81007", "Movies" }, { "81001", "Book & Literature" },
  { "81008", "TV" }, { "81004", "Theater" }, { "81009", "Others" },
}

local function valueSet(list)
  local s = { all = true }
  for _, g in ipairs(list) do s[g[1]] = true end
  return s
end
local MALE_SET, FEMALE_SET = valueSet(MALE_GENRES), valueSet(FEMALE_GENRES)

-- Convert { value, label } entries to select filter options with "All" first.
local function listOptions(list, allValue)
  local opts = { { value = allValue, label = "All" } }
  for _, g in ipairs(list) do table.insert(opts, { value = g[1], label = g[2] }) end
  return opts
end

-- ── Tags ──────────────────────────────────────────────────────────────────────
-- Tag lists from go/pcm/search/get-tag-list (categoryType=4): the 5 advanced
-- search categories, 660 tags with their real numeric IDs. Entries are
-- { id, label }. Each group is sorted alphabetically. To update: open the URL
-- above and replace the entries.
local TAG_GROUPS = {
  fandom = {
    { "51066847", "009-1" },
    { "51067037", "07-Ghost" },
    { "51067021", "A certain magical index" },
    { "51066125", "A Song of Ice and Fire" },
    { "51067032", "Ace of diamond" },
    { "51066842", "Air gear" },
    { "51066822", "Akagami no shirayukihime" },
    { "51066820", "Akame ga kill!" },
    { "51067028", "Akatsuki no yona" },
    { "51066893", "Aldnoah.zero" },
    { "51066122", "Amphibia" },
    { "51066473", "Ancient magus' bride" },
    { "51066827", "Angel beats!" },
    { "51066819", "Angel sanctuary" },
    { "41000059", "Anime" },
    { "51066123", "Archive of our own" },
    { "51066985", "Assassination classroom" },
    { "51066126", "Attack on Titan" },
    { "51066907", "Ayashi no ceres" },
    { "51067048", "Azumanga daioh" },
    { "51066128", "Azur lane" },
    { "51066895", "Baccano!" },
    { "51066996", "Bakugan battle brawlers" },
    { "51066899", "Banana fish" },
    { "51066853", "Beelzebub" },
    { "51066129", "Ben 10" },
    { "51066877", "Berserk" },
    { "51066947", "Beyblade" },
    { "51066816", "Beyond the boundary" },
    { "51066946", "Black butler" },
    { "51067052", "Black cat" },
    { "51066130", "Black Clover" },
    { "51066838", "Black lagoon" },
    { "41000595", "Bleach" },
    { "51066921", "Blood blockade battlefront" },
    { "51067027", "Blood+" },
    { "51066987", "Blue exorcist" },
    { "41000158", "Bnha" },
    { "51066131", "Bridgerton" },
    { "51066886", "Brothers conflict" },
    { "41000415", "BTS" },
    { "51066913", "Bubblegum crisis" },
    { "51067009", "Bungou stray dogs" },
    { "51066976", "Candy candy" },
    { "51067051", "Captain tsubasa" },
    { "51066941", "Cardcaptor sakura" },
    { "51067031", "Cardfight!! vanguard" },
    { "51066132", "Castle" },
    { "51066918", "Chainsaw man" },
    { "51067045", "Chrono crusade" },
    { "51066922", "Chuunibyou demo koi ga shitai" },
    { "51066133", "Cid" },
    { "51066904", "Citrus" },
    { "51066855", "Clamp" },
    { "51066850", "Clannad" },
    { "51066134", "Classroom of the Elite" },
    { "51066835", "Claymore" },
    { "51066136", "Cobra kai" },
    { "51066137", "Code geass" },
    { "51066831", "Count cain series" },
    { "51066991", "Cowboy bebop" },
    { "51066138", "Crossover" },
    { "51066836", "Cyborg 009" },
    { "51066949", "D.gray-Man" },
    { "51066980", "D.n.angel" },
    { "51066859", "Daa! daa! daa!" },
    { "51066139", "Danganronpa" },
    { "51066140", "DanMachi" },
    { "51066141", "Danny phantom" },
    { "51066871", "Date alive" },
    { "41000038", "DC" },
    { "51066938", "Death note" },
    { "51067003", "Demashita! powerpuff girls z" },
    { "51066903", "Demon diary" },
    { "51066142", "Demon Slayer" },
    { "51066954", "Detective conan" },
    { "51067026", "Diabolik lovers" },
    { "51066936", "Digimon" },
    { "41004287", "Douluo Dalu" },
    { "51066823", "Dr. stone" },
    { "41000079", "Dragon Ball" },
    { "51066849", "Dragon knights" },
    { "51066225", "Dream smp" },
    { "51067110", "Dungeons & dragons" },
    { "51066961", "Durarara!!" },
    { "41000868", "Ecchi" },
    { "51066828", "Elfen lied" },
    { "51066146", "Encanto" },
    { "51066892", "Eureka seven" },
    { "51066986", "Eyeshield 21" },
    { "51066147", "Fairy Tail" },
    { "51066036", "Fate Series" },
    { "51066148", "Fate/Stay Night" },
    { "51067035", "Finder series" },
    { "51066149", "Fire emblem" },
    { "51066150", "Five nights at freddy's" },
    { "51066818", "Flame of recca" },
    { "51066858", "Flcl" },
    { "51067044", "Food wars! shokugeki no soma" },
    { "51066965", "Free!" },
    { "51066951", "Fruits basket" },
    { "51066834", "Full metal panic!" },
    { "51066856", "Full moon wo sagashite" },
    { "51066935", "Fullmetal alchemist" },
    { "51066977", "Fushigi yuugi" },
    { "51066861", "Fushigiboshi no futagohime" },
    { "51066869", "Future diary" },
    { "51066843", "G gundam" },
    { "51066955", "Gakuen alice" },
    { "51066151", "Game of Thrones" },
    { "51066153", "Gate" },
    { "51066183", "General" },
    { "51066154", "Genshin Impact" },
    { "51067013", "Get backers" },
    { "51066982", "Ghost hunt" },
    { "51066973", "Gintama" },
    { "51066840", "Girls und panzer" },
    { "51066964", "Gravitation" },
    { "51066963", "Gundam" },
    { "51066837", "Gundam uc" },
    { "51066457", "Gundam wing" },
    { "51066885", "Gunslinger girl" },
    { "51066958", "Haikyuu!!" },
    { "51067038", "Hakuōki" },
    { "51066155", "Halo" },
    { "51067042", "Hamtaro" },
    { "51067055", "Hana yori dango" },
    { "41000413", "Harry Potter" },
    { "51067012", "Haruhi suzumiya" },
    { "51066156", "Hazbin hotel" },
    { "51066962", "Hellsing" },
    { "51066157", "Helluva boss" },
    { "51066458", "Hetalia: axis powers" },
    { "51066158", "High School DxD" },
    { "51067054", "Highschool of the dead" },
    { "51067018", "Hikaru no go" },
    { "51066159", "How to train your dragon" },
    { "51066700", "Howl's moving castle" },
    { "51066968", "Hunter × Hunter" },
    { "51066969", "Inazuma eleven" },
    { "51066845", "Infinite stratos" },
    { "51066882", "Initial d" },
    { "51066926", "Interspecies reviewers" },
    { "51066160", "Inuyasha" },
    { "41000057", "Isekai" },
    { "51066894", "Itazura na kiss" },
    { "51066696", "Jojo's bizarre adventure" },
    { "51067046", "Jujutsu Kaisen" },
    { "51066988", "Junjō romantica" },
    { "51067005", "K project" },
    { "51067014", "K-On!" },
    { "41001151", "K-Pop" },
    { "51067008", "Kagerou project" },
    { "51066824", "Kamichama karin" },
    { "51066874", "Kamisama hajimemashita" },
    { "51066867", "Kannazuki no miko" },
    { "51066876", "Karneval" },
    { "51066939", "Katekyo hitman reborn!" },
    { "51066830", "Kill la kill" },
    { "51066161", "Killing eve" },
    { "51066920", "Kimi no na wa." },
    { "51066898", "Kodomo no omocha" },
    { "51066943", "Kuroko's basketball" },
    { "51066975", "Kyo kara maoh!" },
    { "51066699", "La corda d'oro" },
    { "51066912", "Legal drug" },
    { "51067056", "Little witch academia" },
    { "51067010", "Love hina" },
    { "51067000", "Loveless" },
    { "51066164", "Lucifer" },
    { "51067043", "Lucky star" },
    { "51066879", "Lupin iii" },
    { "51066927", "Made in abyss" },
    { "51066998", "Magi" },
    { "51066887", "Magic kaito" },
    { "51067017", "Magic knight rayearth" },
    { "51066999", "Magical girl lyrical nanoha" },
    { "51066928", "Mahouka koukou no rettousei" },
    { "51066978", "Mai-Hime" },
    { "51067007", "Maid sama!" },
    { "51066889", "Majin tantei nōgami neuro" },
    { "41000197", "Marvel" },
    { "51066166", "Mass effect" },
    { "51066846", "Matantei loki ragnarok" },
    { "51066914", "Medabots" },
    { "51066905", "Megami kouhosei" },
    { "51066167", "Merlin" },
    { "51066994", "Metal fight beyblade" },
    { "51066168", "Miraculous ladybug" },
    { "51066902", "Monster musume" },
    { "51067036", "Mr. osomatsu" },
    { "41006270", "My Hero Academia" },
    { "51066170", "My little pony" },
    { "51067030", "My Teen Romantic Comedy SNAFU" },
    { "51066878", "Nabari no ou" },
    { "41000069", "Naruto" },
    { "51066844", "Natsume's book of friends" },
    { "51066173", "Ncis" },
    { "51067011", "Negima! magister negi magi" },
    { "51066960", "Neon genesis evangelion" },
    { "51067034", "No.6" },
    { "51066900", "Noir" },
    { "51067039", "Noragami" },
    { "51066839", "Nurarihyon no mago" },
    { "51066868", "Oban star-Racers" },
    { "51066841", "Oh my goddess!" },
    { "51066875", "Ōkiku furikabutte" },
    { "41003932", "Omegaverse" },
    { "51066162", "One direction" },
    { "41001958", "One Piece" },
    { "51066174", "One Punch Man" },
    { "51066152", "Original" },
    { "51066815", "Oshi no ko" },
    { "51066945", "Ouran high school host club" },
    { "51066175", "Outlander" },
    { "51066825", "Outlaw star" },
    { "51066176", "Overlord" },
    { "51066981", "Pandora hearts" },
    { "51066178", "Paw patrol" },
    { "51066881", "Peacemaker kurogane" },
    { "51066180", "Percy Jackson" },
    { "51066181", "Persona series" },
    { "51066832", "Pet shop of horrors" },
    { "51067364", "Phantom blade zero" },
    { "41000232", "Pokemon" },
    { "51066862", "Prétear" },
    { "51067049", "Pretty cure" },
    { "51066944", "Prince of tennis" },
    { "51066873", "Princess mononoke" },
    { "51067025", "Princess tutu" },
    { "51066829", "Psycho-Pass" },
    { "51066997", "Puella magi madoka magica" },
    { "51066953", "Ranma½" },
    { "51067023", "Re:Zero" },
    { "51067024", "Revolutionary girl utena" },
    { "51066908", "Riddle story of devil" },
    { "51067002", "Ronin warriors" },
    { "51067016", "Rosario + vampire" },
    { "51066864", "Rozen maiden" },
    { "51066952", "Rurouni kenshin" },
    { "41001416", "RWBY" },
    { "51066937", "Sailor moon" },
    { "51066950", "Saint seiya" },
    { "51066888", "Saiunkoku monogatari" },
    { "51066967", "Saiyuki" },
    { "51066901", "Samurai 7" },
    { "51067040", "Samurai champloo" },
    { "51067041", "Samurai deeper kyo" },
    { "51067020", "Sekaiichi hatsukoi" },
    { "51066880", "Sekirei" },
    { "51066186", "Self Insert" },
    { "51067050", "Sengoku basara" },
    { "51067022", "Seraph of the end" },
    { "51067057", "Sgt. frog" },
    { "51066165", "Shadowhunters" },
    { "51066959", "Shaman king" },
    { "51066957", "Shugo chara!" },
    { "51066923", "Skip and loafer" },
    { "51066984", "Skip beat!" },
    { "51066989", "Slam dunk" },
    { "51066974", "Slayers" },
    { "41000816", "SMA" },
    { "41000499", "Smut" },
    { "51066187", "Sonic the hedgehog" },
    { "51066948", "Soul eater" },
    { "51066896", "Sound! euphonium" },
    { "51066848", "Special a" },
    { "51066189", "Spider-Man" },
    { "51066851", "Spiral: the bonds of reasoning" },
    { "51067001", "Spirited away" },
    { "51066190", "Spy × family" },
    { "41000065", "Star wars" },
    { "51066325", "Station 19" },
    { "51066191", "Stranger things" },
    { "51066833", "Strawberry panic!" },
    { "51066857", "Strike witches" },
    { "51066192", "Supergirl" },
    { "51065923", "Supernatural" },
    { "51066979", "Sword art online" },
    { "51066917", "Symphogear" },
    { "51066995", "Tenchi muyo!" },
    { "51066872", "Tengen toppa gurren lagann" },
    { "51066135", "The 100" },
    { "51066909", "The big o" },
    { "51066865", "The cat returns" },
    { "51066924", "The dangers in my heart" },
    { "51066906", "The devil is a part-Timer!" },
    { "51066474", "The disastrous life of saiki k." },
    { "51067033", "The familiar of zero" },
    { "51066919", "The heroic legend of arslan" },
    { "51066114", "The lord of the rings" },
    { "51066163", "The loud house" },
    { "51066177", "The owl house" },
    { "51066860", "The promised neverland" },
    { "51066916", "The quintessential quintuplets" },
    { "51066852", "The rose of versailles" },
    { "51067029", "The seven deadly sins" },
    { "51066883", "The Tyrant Falls in Love" },
    { "51066196", "The Vampire Diaries" },
    { "51066983", "The vision of escaflowne" },
    { "51066870", "The wallflower" },
    { "51066198", "The witcher" },
    { "51067047", "Tiger & bunny" },
    { "51066866", "To love-Ru" },
    { "51066695", "Toilet-Bound hanako-Kun" },
    { "51066993", "Tokyo ghoul" },
    { "51066972", "Tokyo mew mew" },
    { "51066193", "Tokyo revengers" },
    { "51066910", "Toradora!" },
    { "51066194", "Transformers" },
    { "51066990", "Trigun" },
    { "51067053", "Trinity blood" },
    { "51066966", "Tsubasa: reservoir chronicle" },
    { "51066195", "Twilight" },
    { "51067019", "Uta no prince-Sama" },
    { "51066863", "Vampire hunter d" },
    { "51066956", "Vampire knight" },
    { "51066197", "Wattpad" },
    { "51066970", "Weiss kreuz" },
    { "51066817", "Witch hunter robin" },
    { "51066698", "Wolf's rain" },
    { "51066199", "Worm" },
    { "51067004", "X/1999" },
    { "51067006", "Xxxholic" },
    { "51066992", "Yami no matsuei" },
    { "41000091", "Yaoi" },
    { "51066915", "Your lie in april" },
    { "51066884", "Yowamushi pedal" },
    { "51066942", "Yu yu hakusho" },
    { "51066934", "Yu-Gi-Oh!" },
    { "51066911", "Yumeiro pâtissière" },
    { "41001289", "Yuri" },
    { "51066971", "Yuri!!! on ice" },
    { "51066854", "Yuru yuri" },
    { "51066826", "Zatch bell!" },
    { "51066200", "Zootopia" },
  },
  setting = {
    { "51065556", "Abusive love" },
    { "51065871", "Abyss" },
    { "51067149", "Add Point" },
    { "41005437", "Advanced Technology" },
    { "51066005", "Alternate World" },
    { "51065853", "Another World" },
    { "41000329", "Apocalypse" },
    { "41001400", "Arranged marriage" },
    { "51008740", "Beast Taming" },
    { "51067145", "Beast Taming (2)" },
    { "41000096", "Bl" },
    { "51006885", "Campus" },
    { "51065999", "Card" },
    { "51065896", "Cheats" },
    { "51001460", "Childhood sweethearts" },
    { "51067137", "Clan" },
    { "41004187", "Contract marriage" },
    { "51067206", "Countryside" },
    { "51066070", "Cthulhu" },
    { "41000224", "Cultivation" },
    { "51066272", "Cyberpunk" },
    { "51067181", "Doomsday" },
    { "51066033", "Dynasty" },
    { "41001307", "Eastern" },
    { "51003369", "Enemies to lovers" },
    { "41000437", "Entertainment" },
    { "41000956", "Esports" },
    { "41000331", "Family" },
    { "51051471", "Fated love" },
    { "41000352", "First love" },
    { "41005971", "Flash marriage" },
    { "51066270", "Food" },
    { "51066275", "Football" },
    { "41002695", "Forbidden love" },
    { "51017528", "Friends to lovers" },
    { "41000861", "Future" },
    { "51066328", "Gene" },
    { "41004299", "Genes" },
    { "51067187", "Global" },
    { "51067222", "Hidden Identities" },
    { "51031547", "Hidden marriage" },
    { "51065911", "High Tech" },
    { "41000444", "Historical" },
    { "51065976", "History" },
    { "51065921", "Horror" },
    { "51065555", "Human and beast" },
    { "51066100", "Infinite" },
    { "51066117", "Infinity" },
    { "41006976", "Interstellar" },
    { "51067135", "Journey to the West" },
    { "51067152", "Journey to the West (2)" },
    { "51067167", "Kaidan" },
    { "51067064", "LitRPG" },
    { "51047692", "Live Streaming" },
    { "51065951", "Livestream" },
    { "51035698", "Love after marriage" },
    { "41000045", "Love triangle" },
    { "41000274", "Mafia" },
    { "41000884", "Magic" },
    { "51065843", "Martial Arts" },
    { "41001153", "Mecha" },
    { "51067186", "Military" },
    { "51067253", "Mission" },
    { "41002301", "MMORPG" },
    { "41003070", "Multiple Identities" },
    { "51067154", "Multiverse" },
    { "41000216", "Myth" },
    { "41004339", "No romance" },
    { "51001182", "Non-human" },
    { "51065870", "Online Game" },
    { "51067085", "Overimaginative" },
    { "51066311", "Parallel World" },
    { "51066083", "Paranormal" },
    { "41000583", "Poor to Rich" },
    { "51067150", "Qi" },
    { "41000147", "R18" },
    { "51007341", "Rich family" },
    { "51008739", "Royal Family" },
    { "51066277", "Sect" },
    { "41001399", "Showbiz" },
    { "51067249", "Simulation Game" },
    { "51065946", "Space" },
    { "51066397", "Spiritual Recovery" },
    { "51066310", "Steampunk" },
    { "51008618", "Summons" },
    { "41001330", "Superpowers" },
    { "41002699", "Survival Game" },
    { "41004018", "Sweet love" },
    { "51065857", "Sword and Magic" },
    { "41000016", "System" },
    { "51066233", "Technology" },
    { "41000459", "Teen" },
    { "51067153", "Thug" },
    { "51048032", "Trial marriage" },
    { "41001071", "Undead" },
    { "41002630", "Urban" },
    { "41001486", "Video Game" },
    { "51066230", "Virtual Reality" },
    { "41001805", "Wizards" },
    { "51061183", "Womens world" },
    { "51065900", "Workplace" },
    { "51067151", "Wukong" },
    { "41000298", "Xianxia" },
    { "51067155", "Yakuza" },
    { "51065893", "Zombie" },
  },
  plot = {
    { "51066416", "18+" },
    { "51066252", "1v1" },
    { "41000228", "Academy" },
    { "51067300", "Accidental marriage" },
    { "41000121", "Action" },
    { "41000120", "Adventure" },
    { "51067202", "Age gap" },
    { "51066086", "Amnesia" },
    { "51067179", "Anti-Routine" },
    { "51066091", "Betray" },
    { "41000293", "Betrayal" },
    { "51066089", "Betrayed" },
    { "51065931", "Book Transmigration" },
    { "51066011", "Cheat" },
    { "51065979", "Cheating" },
    { "41005410", "Cohabitation" },
    { "51003564", "Conquer" },
    { "41003727", "Counterattack" },
    { "41005130", "Crossdressing" },
    { "41000403", "Crush" },
    { "51065908", "Deception" },
    { "51067257", "Disaster" },
    { "51065898", "Divorce" },
    { "51065889", "Esport" },
    { "51067180", "Eternal" },
    { "41000033", "Evolution" },
    { "51065864", "Exposure" },
    { "51003589", "Face Slapping" },
    { "51067301", "Face Slapping (2)" },
    { "41005936", "Fake Identity" },
    { "51066071", "Farming" },
    { "51067192", "Farming & business" },
    { "51067244", "Feeling Good" },
    { "51066340", "Fishing" },
    { "51065974", "Flirt" },
    { "51066024", "Forced love" },
    { "51067278", "Fortune Telling" },
    { "51005231", "Getting back together" },
    { "51065917", "Golden Finger" },
    { "51065863", "Group pampering" },
    { "51067193", "Grovelling ex" },
    { "51066334", "Happy Ending" },
    { "51065557", "Identity exchange" },
    { "41001496", "Immortal" },
    { "41003255", "Kidnap" },
    { "51066426", "King Comeback" },
    { "41001351", "Kingdom Building" },
    { "41000578", "Level Up" },
    { "51067182", "Longevity" },
    { "41005570", "Love at first sight" },
    { "51065877", "Marriage" },
    { "51067144", "Misunderstanding" },
    { "41003628", "Mutation" },
    { "51067147", "No Harem" },
    { "51006072", "One night stand" },
    { "41000799", "Overpowered" },
    { "51003788", "Powerful couple" },
    { "41003638", "Pregnancy" },
    { "51066265", "Pretend to Be a Fool" },
    { "51065986", "Rapid Development" },
    { "51053152", "Rare Bloodline" },
    { "41000125", "Rebirth" },
    { "41000075", "Reincarnation" },
    { "51067194", "Rejected" },
    { "41000019", "Revenge" },
    { "51067136", "Reverse harem" },
    { "41000010", "Romance" },
    { "51067122", "Secret baby" },
    { "41004250", "Shapeshifter" },
    { "51053709", "Sign-in" },
    { "51066030", "Simulator" },
    { "51067292", "Storage Space" },
    { "51065895", "Strong Acting Weak" },
    { "51011059", "Substitute" },
    { "51065861", "Summon" },
    { "51065992", "Super Rich" },
    { "51065879", "Superpower" },
    { "41000052", "Survival" },
    { "51065939", "Suspense" },
    { "51063747", "The Strong Acting Weak" },
    { "51066092", "Thriller" },
    { "51067230", "Time Travel" },
    { "51065949", "Transformation" },
    { "41000132", "Transmigration" },
    { "41004611", "Trauma" },
    { "51067178", "Unstoppable" },
    { "51067166", "Warm" },
    { "41000074", "Weak to Strong" },
    { "51066451", "Zero to Hero" },
  },
  character = {
    { "41000683", "Abandoned" },
    { "51067190", "Abused fl" },
    { "51067157", "Aloof" },
    { "41001960", "Alpha" },
    { "51065891", "Ancient Gods" },
    { "41001260", "Angel" },
    { "41000015", "Antihero" },
    { "51067171", "Arrogant" },
    { "41003637", "Baby" },
    { "41002706", "Bad boy" },
    { "41004234", "Beauty" },
    { "51047674", "Big Shot" },
    { "51066085", "Billionaire" },
    { "51023455", "Businesswoman" },
    { "51067184", "Calm" },
    { "41000316", "CEO" },
    { "51067303", "CEO (2)" },
    { "51067164", "Chuunibyou" },
    { "51067177", "Cold-Blooded" },
    { "51016707", "Cool guy" },
    { "51067161", "Cynical" },
    { "51065860", "Demon King" },
    { "51065938", "Detective" },
    { "41000676", "Devil" },
    { "51067196", "Disciples" },
    { "41001684", "Doctor" },
    { "51067175", "Domineering" },
    { "41000020", "Dragon" },
    { "51063748", "Egoist" },
    { "51067173", "Elegant" },
    { "41000988", "Elves" },
    { "51067163", "Ethereal" },
    { "51067185", "Eunuch" },
    { "51007069", "Ex" },
    { "51067328", "Fated mate" },
    { "41001092", "Genius" },
    { "51065966", "Goddess" },
    { "51065874", "Gourmet" },
    { "41000037", "Harem" },
    { "51019894", "Heartthrob" },
    { "51067188", "Heiress" },
    { "41000345", "Hentai" },
    { "51067111", "Hero" },
    { "51067168", "Heroic" },
    { "51067302", "Hidden Identity" },
    { "51063749", "High IQ" },
    { "51067169", "Horny" },
    { "51067198", "Hot-Blooded" },
    { "51067159", "Humorous" },
    { "51067176", "Hypocritical" },
    { "51066331", "Immortals" },
    { "41002592", "Killer" },
    { "51065868", "Legend" },
    { "51066084", "Luna" },
    { "51065856", "Mage" },
    { "51022040", "Mary sue" },
    { "51067197", "Master" },
    { "51066321", "Mind Reading" },
    { "51065973", "Miracle Doctor" },
    { "51067160", "Motivated" },
    { "41001075", "Ninja" },
    { "51066439", "No Harem" },
    { "41004019", "NPC" },
    { "51033398", "Ordinary" },
    { "51067165", "Otaku" },
    { "51067158", "Pessimistic" },
    { "41001868", "Possessive" },
    { "51067297", "Powerful couple" },
    { "51066023", "Prince" },
    { "41002694", "Princess" },
    { "51067162", "Proud" },
    { "51067304", "Quick Transmigration" },
    { "51064304", "Rich daughter" },
    { "51063750", "Righteous" },
    { "51067076", "Scheming" },
    { "51066356", "School Hero" },
    { "51010291", "Seductive" },
    { "51067172", "Sexy" },
    { "41001650", "Shonen" },
    { "41004094", "Side Character" },
    { "51048692", "Single Female Lead" },
    { "51067174", "Sinister" },
    { "51066016", "Slave" },
    { "51066051", "Soldier" },
    { "51028654", "Son-In-Law" },
    { "51065935", "Special Agent" },
    { "51015810", "Stepmom" },
    { "51065862", "Strong Female Lead" },
    { "51067191", "Strong fl" },
    { "51065927", "Succubus" },
    { "51065962", "Summoner" },
    { "41002788", "Superstar" },
    { "51067288", "Triplets" },
    { "51067170", "Tsundere" },
    { "51066308", "Twin" },
    { "51067195", "Twins" },
    { "51067221", "Tycoon" },
    { "51064558", "Unprincipled" },
    { "41000024", "Vampire" },
    { "41001702", "Villain" },
    { "51065970", "War God" },
    { "51065858", "Warrior" },
    { "41000025", "Werewolf" },
    { "51066088", "Witch" },
    { "51066396", "Wizard" },
    { "51067183", "Yandere" },
  },
  tone = {
    { "41000629", "Angst" },
    { "51046428", "Blood Pumping" },
    { "41000170", "Comedy" },
    { "51067313", "Comic" },
    { "41000165", "Dark" },
    { "51065560", "Detailed" },
    { "51065559", "Dramatic" },
    { "51003261", "Fast-Paced" },
    { "51004627", "Healing" },
    { "51067308", "Hot" },
    { "51067156", "Hot-Blooded" },
    { "51065873", "Humor" },
    { "51010858", "Invincible" },
    { "41000776", "Light Novel" },
    { "51016596", "Multiple Leads" },
    { "41000066", "Mystery" },
    { "51052957", "No Cheats" },
    { "51012180", "Positive" },
    { "41003852", "Scary" },
    { "41006586", "Serious" },
    { "41001297", "Slice of Life" },
    { "41001626", "Sweet" },
    { "41000051", "Tragedy" },
    { "51005555", "Twisted" },
  },
}

-- Tags that exist in the NOVEL advanced search
-- (go/pcm/search/get-tag-list?categoryType=1, 253 tags) plus Isekai, Smut and
-- Ecchi, which the old novel source offered through tag pages. "id name": the
-- name is used by the /tags/{name}-novel page. All are inside TAG_GROUPS.
local NOVEL_TAG_RAW = [[
41000010 romance
41000015 antihero
41000016 system
41000019 revenge
41000020 dragon
41000024 vampire
41000025 werewolf
41000033 evolution
41000037 harem
41000051 tragedy
41000052 survival
41000057 isekai
41000066 mystery
41000074 weaktostrong
41000075 reincarnation
41000120 adventure
41000121 action
41000125 rebirth
41000132 transmigration
41000147 r18
41000165 dark
41000170 comedy
41000216 myth
41000224 cultivation
41000228 academy
41000274 mafia
41000293 betrayal
41000298 xianxia
41000316 ceo
41000329 apocalypse
41000345 hentai
41000437 entertainment
41000444 historical
41000499 smut
41000578 levelup
41000583 poortorich
41000676 devil
41000683 abandoned
41000776 lightnovel
41000799 overpowered
41000861 future
41000868 ecchi
41000884 magic
41000956 esports
41000988 elves
41001071 undead
41001075 ninja
41001092 genius
41001153 mecha
41001260 angel
41001297 sliceoflife
41001307 eastern
41001330 superpowers
41001351 kingdombuilding
41001399 showbiz
41001486 videogame
41001496 immortal
41001650 shonen
41001684 doctor
41001702 villain
41001805 wizards
41002301 mmorpg
41002592 killer
41002630 urban
41002699 survivalgame
41002788 superstar
41003070 multipleidentities
41003628 mutation
41003727 counterattack
41003852 scary
41004019 npc
41004094 sidecharacter
41004234 beauty
41004250 shapeshifter
41004299 genes
41004611 trauma
41005437 advancedtechnology
41005936 fakeidentity
41006976 interstellar
51001182 nonhuman
51003261 fastpaced
51003564 conquer
51003589 faceslapping
51006885 campus
51008618 summons
51008739 royalfamily
51008740 beasttaming
51010858 invincible
51012180 positive
51015810 stepmom
51016596 multipleleads
51019894 heartthrob
51028654 son-in-law
51033398 ordinary
51046428 bloodpumping
51047674 bigshot
51047692 livestreaming
51048692 singlefemalelead
51052957 nocheats
51053152 rarebloodline
51053709 signin
51063747 thestrongactingweak
51063748 egoist
51063749 highiq
51063750 righteous
51064558 unprincipled
51065843 martialarts
51065853 anotherworld
51065856 mage
51065857 swordandmagic
51065858 warrior
51065860 demonking
51065861 summon
51065862 strongfemalelead
51065864 exposure
51065868 legend
51065870 onlinegame
51065871 abyss
51065873 humor
51065874 gourmet
51065879 superpower
51065889 esport
51065891 ancientgods
51065893 zombie
51065895 strongactingweak
51065896 cheats
51065898 divorce
51065900 workplace
51065908 deception
51065911 hightech
51065917 goldenfinger
51065921 horror
51065927 succubus
51065931 booktransmigration
51065935 specialagent
51065938 detective
51065939 suspense
51065946 space
51065949 transformation
51065951 livestream
51065962 summoner
51065966 goddess
51065970 wargod
51065973 miracledoctor
51065974 flirt
51065976 history
51065979 cheating
51065986 rapiddevelopment
51065992 superrich
51065999 card
51066005 alternateworld
51066011 cheat
51066016 slave
51066023 prince
51066030 simulator
51066033 dynasty
51066051 soldier
51066070 cthulhu
51066071 farming
51066085 billionaire
51066086 amnesia
51066088 witch
51066089 betrayed
51066091 betray
51066092 thriller
51066100 infinite
51066117 infinity
51066230 virtualreality
51066233 technology
51066265 pretendtobeafool
51066270 food
51066272 cyberpunk
51066275 football
51066277 sect
51066308 twin
51066310 steampunk
51066311 parallelworld
51066321 mindreading
51066328 gene
51066331 immortals
51066334 happyending
51066340 fishing
51066356 schoolhero
51066396 wizard
51066397 spiritualrecovery
51066416 18
51066426 kingcomeback
51066439 no-harem
51066451 zerotohero
51067064 litrpg
51067076 scheming
51067085 overimaginative
51067111 hero
51067135 journeytothewest
51067137 clan
51067144 misunderstanding
51067145 beasttaming
51067147 noharem
51067149 addpoint
51067150 qi
51067151 wukong
51067152 journeytothewest
51067153 thug
51067154 multiverse
51067155 yakuza
51067156 hot-blooded
51067157 aloof
51067158 pessimistic
51067159 humorous
51067160 motivated
51067161 cynical
51067162 proud
51067163 ethereal
51067164 chuunibyou
51067165 otaku
51067166 warm
51067167 kaidan
51067168 heroic
51067169 horny
51067170 tsundere
51067171 arrogant
51067172 sexy
51067173 elegant
51067174 sinister
51067175 domineering
51067176 hypocritical
51067177 cold-blooded
51067178 unstoppable
51067179 anti-routine
51067180 eternal
51067181 doomsday
51067182 longevity
51067183 yandere
51067184 calm
51067185 eunuch
51067186 military
51067187 global
51067196 disciples
51067197 master
51067198 hotblooded
51067206 countryside
51067221 tycoon
51067222 hiddenidentities
51067230 timetravel
51067244 feelinggood
51067249 simulationgame
51067253 mission
51067257 disaster
51067278 fortunetelling
51067292 storagespace
51067301 faceslapping
51067302 hiddenidentity
51067303 ceo
51067304 quicktransmigration
51067308 hot
51067313 comic
]]

local TAG_ORDER_FANFIC = { "fandom", "setting", "plot", "character", "tone" }
-- In novel mode the fandom group (almost entirely fanfic) goes last.
local TAG_ORDER_NOVEL  = { "setting", "plot", "character", "tone", "fandom" }
local TAG_TITLES = { fandom = "Fandom", setting = "Setting", plot = "Plot", character = "Character/Role", tone = "Tone" }

-- Numeric tag id -> internal tag name for tags that exist for novels. Used to
-- (a) know which tags are valid in novel mode and (b) build the fallback
-- /tags/{name}-novel page.
local NOVEL_TAG = {}
for tid, tname in NOVEL_TAG_RAW:gmatch("(%d+)%s+([%w%-]+)") do NOVEL_TAG[tid] = tname end

-- Options of a tag group. In novel mode, tags that do NOT exist in the novel
-- list get " (F)" (Fanfic only) so users do not pick them expecting novel
-- filtering. The fandom group is not marked: its title explains it.
local function tagOptions(group, novelMode)
  local opts = {}
  for _, t in ipairs(TAG_GROUPS[group]) do
    local label = t[2]
    if novelMode and group ~= "fandom" and not NOVEL_TAG[t[1]] then label = label .. " (F)" end
    table.insert(opts, { value = t[1], label = label })
  end
  return opts
end

local function tagTitle(group, novelMode)
  local title = TAG_TITLES[group]
  if novelMode and group == "fandom" then
    title = title .. " (Fanfic tags; Isekai, Smut and Ecchi also work for Novels)"
  end
  return title .. " — tap once to include, twice to exclude"
end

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

local function absUrl(href, base)
  return LIB("urls").absUrl(base or baseUrl, href)
end

-- Engine global url_encode delegates to the shared catalog lib.
local url_encode = function(s) return LIB("catalog").urlEncode(s) end

-- First n elements of a list.
local function firstN(list, n)
  local out = {}
  for i = 1, math.min(#list, n) do out[i] = list[i] end
  return out
end

-- ── Tag names (simple search) ─────────────────────────────────────────────────

-- Tag name as sent by the site: lowercase, no control characters, collapsed
-- spaces ("  High  School DxD " -> "high school dxd").
local function cleanTagName(v)
  v = tostring(v or ""):lower()
  v = v:gsub("%c", " ")
  v = v:gsub("%s+", " ")
  v = v:gsub("^ ", "")
  v = v:gsub(" $", "")
  return v
end

-- Value of the tagName parameter. The engine's url_encode is Java URLEncoder
-- (spaces become "+"); the site sends %20, so it is emulated ("/" becomes %2F:
-- "fate/stay night" works).
local function tagNameParam(name)
  local e = url_encode(name) or ""
  return (e:gsub("%+", "%%20"))
end

-- Slug of the HTML tag pages (/tags/{slug}-novel): the name with spaces as
-- hyphens and encoded ("fate/stay night" -> "fate%2Fstay-night"). This rule
-- matches all 95 real links in the user's sample HTML.
local function tagSlug(name)
  local e = url_encode((name:gsub(" ", "-"))) or ""
  return e
end

-- The field accepts free text and people often type the URL slug
-- ("High-School-DxD"), but the API wants the real name ("high school dxd").
-- Variants to try, in order and without duplicates: as-is, hyphens -> spaces,
-- spaces -> hyphens and no spaces.
local function tagVariants(name)
  local out, seen = {}, {}
  local function add(v)
    if v ~= "" and not seen[v] then
      seen[v] = true
      table.insert(out, v)
    end
  end
  add(name)
  if name:find("-", 1, true) then add((name:gsub("%-", " "))) end
  if name:find(" ", 1, true) then
    add((name:gsub(" ", "-")))
    add((name:gsub(" ", "")))
  end
  return out
end

-- "mode|typed name" -> variant that actually returned books, so following
-- pages do not retry previous variants.
local _tagVariant = {}

-- HTML cards contain /book/{slug}_{id}; JSON APIs only contain the id. All
-- URLs are normalized to /book/{id} on www (the site resolves it without a
-- slug, confirmed in the fanfic source) so the same book never gets two URLs
-- depending on where it came from, nor a mobile host URL (the app associates
-- each URL with the source whose baseUrl contains it).
--
-- NOTE: Lua patterns (string.match) are used here, NOT regex_match: the
-- engine's regex_match returns COMPLETE matches, not capture groups (and an
-- empty table if none), so m[1] would be "/book/slug_123..." and not the id.
local function bookUrlFromHref(href)
  href = tostring(href or "")
  if href == "" then return "" end
  local path = (href:gsub("[?#].*$", ""))   -- strip query and fragment
  local id = path:match("/book/[^/]*_(%d%d%d%d%d%d%d%d+)/?$")   -- /book/{slug}_{id}
          or path:match("/book/(%d%d%d%d%d%d%d%d+)/?$")         -- /book/{id}
  if id then return WWW_BASE .. "book/" .. id end
  return absUrl(href, WWW_BASE)
end

-- "4.57" from text that may contain extra content (stars, spaces...).
local function ratingFromText(t)
  t = tostring(t or "")
  return t:match("%d+%.%d+") or t:match("%d+") or ""
end

-- The real cover is in data-original; src is usually a generic placeholder
-- identical across all cards. data: URIs are discarded.
local function pickCover(scopeHtml, selector)
  for _, attr in ipairs({ "data-original", "data-src", "src" }) do
    local v = html_attr(scopeHtml, selector, attr)
    if v ~= "" and not string_starts_with(v, "data:") then return absUrl(v, WWW_BASE) end
  end
  return ""
end

-- Accumulate books without duplicates (by URL). Returns the list and an add
-- function.
local function newCollector()
  local items, seen = {}, {}
  local function add(title, href, cover, rating)
    title = string_clean(title or "")
    local url = bookUrlFromHref(href)
    if title == "" or url == "" or seen[url] then return end
    seen[url] = true
    local item = { title = title, url = url, cover = cover or "" }
    if rating and rating ~= "" then item.rating = rating end
    table.insert(items, item)
  end
  return items, add
end

-- Book detail page. The engine shares one request across the getters of a
-- single book() and drops it afterwards, so nothing is cached here (a
-- plugin-side cache would live for the whole session and show stale data).
local function fetchBookPage(bookUrl)
  local r = http_get(bookUrl)
  if r and r.success and r.body and r.body ~= "" then return r.body end
  log_error("webnovel: failed to load " .. tostring(bookUrl) .. " (HTTP " .. tostring(r and r.code) .. ")")
  return nil
end

-- Clean the book URL to build "<url>/catalog": no query, no fragment, no
-- trailing "/" and no existing "/catalog".
local function cleanBookUrl(u)
  u = tostring(u or "")
  u = regex_replace(u, "[?#].*$", "")
  u = regex_replace(u, "/+$", "")
  u = regex_replace(u, "/catalog$", "")
  return u
end

-- CSRF token from the SAME host that receives the request. If there is no
-- cookie, nothing is sent: categoryAjax works without a token.
local function cookieToken(base)
  local cookies = get_cookies(base)
  local token = cookies and cookies["_csrfToken"]
  if token and token ~= "" then return token end
  return ""
end

-- get-search-list asks for _csrfToken as a query parameter ("double submit
-- cookie": the server gives it as a cookie to any visitor and expects it in
-- the URL too). If the cookie is not there yet (first use), a light request
-- fetches it; the cookie is per host, so it works for both modes.
-- No fixed token is used: the browser token is per session and expires.
local function ensureCsrfToken()
  local cookies = get_cookies(M_BASE)
  local token = cookies and cookies["_csrfToken"]
  if token and token ~= "" then return token end
  for _, warm in ipairs({ M_BASE .. "stories/fanfic-anime-comics", M_BASE .. "stories/novel", M_BASE }) do
    http_get(warm)
    cookies = get_cookies(M_BASE)
    token = cookies and cookies["_csrfToken"]
    if token and token ~= "" then return token end
  end
  return ""
end

local function applyStandardContentTransforms(text)
  text = LIB("content").standardTransforms(text, { domain = baseUrl, lang = "en" })
  if text == "" then return "" end
  -- Only lines that ARE an end marker: [End], [THE END], [Chapter End],
  -- [End of Chapter 12 ...]. The previous version removed any bracketed line
  -- containing "end" anywhere: "[Endurance +2]", "[Defend]" or "[Legend]"
  -- (typical system windows in fanfics) were lost.
  text = regex_replace(text, "(?im)^\\s*\\[\\s*(?:the\\s+|chapter\\s+)?end(?:\\s+of\\b[^\\]\\n]*)?\\s*\\]\\s*(\\r?\\n|$)", "")
  text = string_trim(text)
  text = regex_replace(text, "\\n{3,}", "\n\n")
  return text
end

-- ── Parsers ───────────────────────────────────────────────────────────────────

-- Cards from listing pages (/stories/novel*, /stories/fanfic-*): li inside
-- .j_category_wrapper -> .g_thumb[title][href], rating in the first strong of
-- p.df.aic (structure already used by both sources). If the site changes the
-- container, generic fallback: any li with a.g_thumb (same card used by search
-- and tags).
local function parseStoriesPage(html)
  local items, add = newCollector()
  for _, li in ipairs(html_select(html, ".j_category_wrapper li")) do
    local gt = html_select_first(li.html, ".g_thumb")
    if gt then
      local rs = html_select_first(li.html, "p.df.aic strong span")
      add(gt.title, gt.href, pickCover(li.html, ".g_thumb img"), rs and ratingFromText(rs.text))
    end
  end
  if #items > 0 then return items end

  for _, li in ipairs(html_select(html, "li")) do
    local gt = html_select_first(li.html, "a.g_thumb[href]")
    if gt then
      local rs = html_select_first(li.html, ".g_star_num")
      add(gt.title, gt.href, pickCover(li.html, ".g_thumb img"), rs and ratingFromText(rs.text))
    end
  end
  return items
end

-- Tag page (/tags/{tag}-novel on www.webnovel.com): cards .g_book_item ->
-- a.c_000[href][title], cover in .g_thumb img[data-original], rating in
-- .g_star_num small (structure confirmed in the fanfic source; novels use the
-- same template). If it does not match, try the generic parseStoriesPage card.
local function parseTagPage(html)
  local items, add = newCollector()
  for _, item in ipairs(html_select(html, ".g_book_item")) do
    local a = html_select_first(item.html, "a.c_000[href]")
    if a then
      local rs = html_select_first(item.html, ".g_star_num small")
      add(a.title, a.href, pickCover(item.html, ".g_thumb img"), rs and ratingFromText(rs.text))
    end
  end
  if #items > 0 then return items end
  return parseStoriesPage(html)
end

-- Response of go/pcm/search/get-search-list: data.bookInfos[] has bookId/
-- bookName/totalScore/coverUpdateTime but NO slug or assembled cover URL;
-- both are built by hand. data.last=false means there are more pages.
local function parseSearchListJson(body)
  local data = json_parse(body)
  if not data then return {}, false, "response is not JSON" end
  if data.code ~= 0 or not data.data then
    return {}, false, "code=" .. tostring(data.code) .. " msg=" .. tostring(data.msg)
  end
  local d = data.data
  local items = {}
  for _, b in ipairs(d.bookInfos or {}) do
    local bookId = tostring(b.bookId or "")
    if bookId ~= "" then
      local item = {
        title = string_clean(b.bookName or ""),
        url   = WWW_BASE .. "book/" .. bookId,
        cover = absUrl("//book-pic.webnovel.com/bookcover/" .. bookId
                .. "?imageMogr2/thumbnail/150x&imageId=" .. tostring(b.coverUpdateTime or ""), WWW_BASE),
      }
      if b.totalScore and b.totalScore ~= 0 then
        item.rating = tostring(b.totalScore)
      end
      table.insert(items, item)
    end
  end
  -- an empty page never has a "next" (avoids looping if "last" is missing)
  local hasNext = #items > 0 and d.last ~= true
  return items, hasNext, nil
end

-- Response of go/pcm/category/categoryAjax and go/pcm/seo/getTagBookList (same
-- shape): data.items[] has bookId (string), bookName, totalScore,
-- coverUpdateTime / bookCoverId...; data.isLast is 0/1. Extra blocks
-- (categoryItems, recommend, user...) are ignored. Book URL is /book/{id} and
-- the cover is built from bookId + coverUpdateTime (or bookCoverId).
local function parseCategoryJson(body)
  local data = json_parse(body)
  if not data then return {}, false, "response is not JSON" end
  if data.code ~= 0 or not data.data then
    return {}, false, "code=" .. tostring(data.code) .. " msg=" .. tostring(data.msg)
  end
  local d = data.data
  local items = {}
  for _, b in ipairs(d.items or {}) do
    local bookId = tostring(b.bookId or "")
    local title  = string_clean(b.bookName or "")
    if bookId ~= "" and title ~= "" then
      -- categoryAjax sends coverUpdateTime; getTagBookList (simple search)
      -- sends bookCoverId (same value, same use in the cover URL).
      local item = {
        title = title,
        url   = WWW_BASE .. "book/" .. bookId,
        cover = absUrl("//book-pic.webnovel.com/bookcover/" .. bookId
                .. "?imageMogr2/thumbnail/150x&imageId=" .. tostring(b.coverUpdateTime or b.bookCoverId or ""), WWW_BASE),
      }
      if b.totalScore and b.totalScore ~= 0 then
        item.rating = tostring(b.totalScore)
      end
      table.insert(items, item)
    end
  end
  local isLast = (d.isLast == 1 or d.isLast == true)
  return items, (#items > 0 and not isLast), nil
end

-- ── Requests ──────────────────────────────────────────────────────────────────

-- GET to categoryAjax. Returns { items, hasNext } or nil if the request/JSON
-- failed (a valid empty list is NOT a failure: it means "no results").
-- Parameters: categoryId (0 = whole mode; in fanfic also 81001-81009),
-- categoryType (1 novels / 4 fanfics), bookStatus (0 all, 2 completed,
-- 1 ongoing) and orderBy (see CATEGORY_ORDER).
local function fetchCategoryApi(mode, page, categoryId, status, orderBy)
  local url = WWW_BASE .. "go/pcm/category/categoryAjax?"
  local token = cookieToken(WWW_BASE)
  if token ~= "" then url = url .. "_csrfToken=" .. url_encode(token) .. "&" end
  url = url .. "pageIndex=" .. tostring(page)
             .. "&categoryId=" .. url_encode(categoryId)
             .. "&categoryType=" .. CATEGORY_TYPE[mode]
             .. "&bookStatus=" .. url_encode(status)
             .. "&orderBy=" .. url_encode(orderBy)

  local r = http_get(url, {
    headers = {
      ["Accept"]           = "application/json",
      ["X-Requested-With"] = "XMLHttpRequest",
    }
  })
  if not r.success then
    log_error("webnovel[" .. mode .. "]: categoryAjax HTTP " .. tostring(r.code) .. " (page " .. tostring(page) .. ")")
    return nil
  end
  local items, hasNext, err = parseCategoryJson(r.body)
  if err then
    log_error("webnovel[" .. mode .. "]: categoryAjax " .. err .. " (page " .. tostring(page) .. ")")
    return nil
  end
  return { items = items, hasNext = hasNext }
end

-- GET to get-search-list (advanced search, the only one respecting included/
-- excluded tags). chapterNum "0" = no filter; "1" / "2" / "3" = under 300 /
-- 300–1000 / over 1000 (sent only in novel mode).
local function fetchFilteredApi(mode, page, sex, tagsInc, tagsExc, status, order, chapterNum)
  local token = ensureCsrfToken()
  local url = M_BASE .. "go/pcm/search/get-search-list"
             .. "?_csrfToken=" .. url_encode(token)
             .. "&sex=" .. url_encode(sex)
             .. "&categoryType=" .. CATEGORY_TYPE[mode]
  if #tagsInc > 0 then
    url = url .. "&tagId=" .. url_encode(table.concat(tagsInc, ","))
  end
  if #tagsExc > 0 then
    url = url .. "&negTagId=" .. url_encode(table.concat(tagsExc, ","))
  end
  url = url .. "&bookStatus=" .. url_encode(status)
  -- Popular is the default: orderBy is sent only when another tab is chosen.
  if order ~= "1" then
    url = url .. "&orderBy=" .. url_encode(order)
  end
  url = url .. "&newChapterTime=0&pageIndex=" .. tostring(page)
  if chapterNum and chapterNum ~= "0" then
    url = url .. "&chapterNum=" .. url_encode(chapterNum)
  end

  local r = http_get(url, {
    headers = {
      ["Accept"]           = "application/json",
      ["X-Requested-With"] = "XMLHttpRequest",
    }
  })
  if not r.success then
    log_error("webnovel[" .. mode .. "]: get-search-list HTTP " .. tostring(r.code) .. " (page " .. tostring(page) .. ")")
    return nil
  end
  local items, hasNext, err = parseSearchListJson(r.body)
  if err then
    log_error("webnovel[" .. mode .. "]: get-search-list " .. err .. " (page " .. tostring(page) .. ")")
    return nil
  end
  return { items = items, hasNext = hasNext }
end

-- Novel listing HTML page: /stories/novel or /stories/novel-{genre}-{audience}.
-- sourceType: 0 all, 1 translated, 2 original; MTL (3) asks for
-- translateMode=3&sourceType=1.
local function fetchStoriesHtml(genrePath, page, orderBy, status, ctype)
  local url = WWW_BASE .. "stories/" .. genrePath
             .. "?orderBy=" .. url_encode(orderBy)
             .. "&bookStatus=" .. url_encode(status)
             .. "&pageIndex=" .. tostring(page)
  if ctype == "3" then
    url = url .. "&translateMode=3&sourceType=1"
  else
    url = url .. "&sourceType=" .. url_encode(ctype)
  end

  local r = http_get(url)
  if not r.success then
    log_error("webnovel[novel]: HTML HTTP " .. tostring(r.code) .. " at " .. url)
    return { items = {}, hasNext = false }
  end
  local items = parseStoriesPage(r.body)
  return { items = items, hasNext = #items >= FULL_PAGE }
end

-- Fanfic HTML fallback: m.webnovel.com/stories/fanfic-anime-comics (confirmed
-- in the fanfic source). It ignores order (its Popular/New tabs are JS
-- widgets), so it is always Popular, and only covers Anime & Comics.
local function fetchFanficHtml(page, status)
  local url = M_BASE .. "stories/fanfic-anime-comics?orderBy=1"
             .. "&bookStatus=" .. url_encode(status)
             .. "&pageIndex=" .. tostring(page)
  local r = http_get(url)
  if not r.success then
    log_error("webnovel[fanfic]: HTML HTTP " .. tostring(r.code) .. " at " .. url)
    return { items = {}, hasNext = false }
  end
  local items = parseStoriesPage(r.body)
  return { items = items, hasNext = #items >= FULL_PAGE }
end

-- GET to go/pcm/seo/getTagBookList: the list of a site tag page
-- (/tags/{tag}-novel or -fanfic). Parameters captured by the user: type
-- (1 novels / 4 fanfics), order (see TAGLIST_ORDER), pageIndex (from 1) and
-- tagName (lowercase, spaces as %20). Works WITHOUT a CSRF token; if there is
-- already a cookie it is sent too, as the site does.
-- Returns { items, hasNext }, or nil if the request failed (network, HTTP or
-- non-JSON). A JSON with code!=0 — after a retry with a fresh token, in case
-- the token was rejected — and HTTP 400/404 are treated as an empty list
-- (nonexistent tag).
local function fetchTagApi(mode, tagName, order, page)
  local function request(token)
    local url = M_BASE .. "go/pcm/seo/getTagBookList?"
    if token ~= "" then url = url .. "_csrfToken=" .. url_encode(token) .. "&" end
    url = url .. "type=" .. CATEGORY_TYPE[mode]
               .. "&order=" .. order
               .. "&pageIndex=" .. tostring(page)
               .. "&tagName=" .. tagNameParam(tagName)
    local r = http_get(url, {
      headers = {
        ["Accept"]           = "application/json",
        ["X-Requested-With"] = "XMLHttpRequest",
      }
    })
    if not r.success then return nil, "HTTP " .. tostring(r.code), r.code end
    local items, hasNext, err = parseCategoryJson(r.body)
    if err then return nil, err, nil end
    return { items = items, hasNext = hasNext }
  end

  local first = cookieToken(M_BASE)
  local res, err, code = request(first)
  if res then return res end

  if code == 400 or code == 404 then
    log_info("webnovel[" .. mode .. "]: getTagBookList " .. tostring(err) .. " for '" .. tagName .. "' (missing tag?)")
    return { items = {}, hasNext = false, missing = true }
  end

  -- Valid JSON with code!=0: token rejected? Retry once with a fresh token;
  -- if it still fails, return no results.
  if err and err:find("^code=") then
    local token = ensureCsrfToken()
    if token ~= "" and token ~= first then
      res, err = request(token)
      if res then return res end
    end
    log_info("webnovel[" .. mode .. "]: getTagBookList " .. tostring(err) .. " for '" .. tagName .. "'")
    return { items = {}, hasNext = false }
  end

  log_error("webnovel[" .. mode .. "]: getTagBookList " .. tostring(err) .. " (tag '" .. tagName .. "', page " .. tostring(page) .. ")")
  return nil
end

-- Simple search fallback: the HTML tag page
-- (www.webnovel.com/tags/{slug}-novel or -fanfic). The server renders it with
-- the POPULAR list (20 books, ?pageIndex=N) and g_data.isLast marks the end;
-- the other tabs are JS, so this fallback only gives Popular.
local function fetchTagPageHtml(mode, tagName, page)
  local kind = (mode == "fanfic") and "fanfic" or "novel"
  local url = WWW_BASE .. "tags/" .. tagSlug(tagName) .. "-" .. kind .. "?pageIndex=" .. tostring(page)
  local r = http_get(url)
  if not r.success then
    log_error("webnovel[" .. mode .. "]: tag page HTTP " .. tostring(r.code) .. " at " .. url)
    return { items = {}, hasNext = false }
  end
  local items = parseTagPage(r.body)
  local isLast = r.body:match('g_data%.isLast%s*=%s*"(%d)"')
  local hasNext
  if isLast then
    hasNext = (isLast == "0" and #items > 0)
  else
    hasNext = #items >= FULL_PAGE
  end
  return { items = items, hasNext = hasNext }
end

-- ── Catalog ───────────────────────────────────────────────────────────────────

-- General catalog of the mode (no tag): categoryAjax — the API behind
-- www.webnovel.com/stories/novel and /stories/fanfic tabs — with the chosen
-- order (CATEGORY_ORDER key), 20 books per page. If it fails, or the first
-- page is empty (something abnormal for "whole mode"), the HTML listing page
-- is used (the fanfic one does not support order: always Popular).
local function generalCatalog(mode, page, sortKey)
  local res = fetchCategoryApi(mode, page, "0", "0", CATEGORY_ORDER[sortKey])
  if res and (#res.items > 0 or page > 1) then return res end
  log_info("webnovel[" .. mode .. "]: categoryAjax returned no data; using HTML fallback page")

  if mode == "fanfic" then return fetchFanficHtml(page, "0") end
  return fetchStoriesHtml("novel", page, CATEGORY_ORDER[sortKey], "0", "0")
end

-- SIMPLE search: one tag + order (Popular / Last update / Collection). Does
-- not use any other filter (status, audience, chapters...: tag pages do not
-- have them). Without a tag, the general catalog of the mode with the same order.
local function simpleCatalog(mode, page, filters)
  -- order can only be one of the three tag API values; anything else falls to Popular
  local sortKey = tostring(filters["sort"] or "popular")
  sortKey = LEGACY_SORT[sortKey] or sortKey
  if not TAGLIST_ORDER[sortKey] then
    log_info("webnovel[" .. mode .. "]: '" .. sortKey .. "' does not exist in simple search; using Popular")
    sortKey = "popular"
  end

  -- the app's tag field allows several tags, but the tag page only takes one:
  -- use the last one
  local tags = filters["tag_included"] or {}
  local tagName = ""
  for i = #tags, 1, -1 do
    local n = cleanTagName(tags[i])
    if n ~= "" then
      tagName = n
      break
    end
  end
  if tagName == "" then return generalCatalog(mode, page, sortKey) end

  local order = TAGLIST_ORDER[sortKey]
  local cacheKey = mode .. "|" .. tagName
  local variants = _tagVariant[cacheKey] and { _tagVariant[cacheKey] } or tagVariants(tagName)

  -- try each name variant until one returns books (almost always the first)
  local last = { items = {}, hasNext = false }
  for _, name in ipairs(variants) do
    local res = fetchTagApi(mode, name, order, page)
    if not res then
      -- API failed (network/HTTP): fall back to the HTML tag page, Popular only
      if order ~= "1" then
        log_info("webnovel[" .. mode .. "]: getTagBookList failed; HTML fallback page only offers Popular")
      end
      return fetchTagPageHtml(mode, name, page)
    end
    if #res.items > 0 then
      _tagVariant[cacheKey] = name
      return res
    end
    last = res
  end
  -- The site said the tag does not exist (HTTP 400/404). Show a clear message:
  -- without it the app would show a generic network error, because the last
  -- request failed.
  if last.missing then
    show_error("WebNovel", "The site has no tag named \"" .. tagName .. "\". Pick one of the suggestions in the field.")
    return nil
  end
  return { items = last.items, hasNext = last.hasNext }
end

-- On opening the source: general catalog of the saved mode with "Popular".
function getCatalogList(index)
  return generalCatalog(getMode(), LIB("catalog").nextIndex(index), "popular")
end

-- ── Search ────────────────────────────────────────────────────────────────────
-- "keywords" (plural) works in raw HTTP requests. In fanfic mode add
-- type=fanfic and query the mobile host, as the fanfic source did. Both pages
-- use the same card; book URLs are normalized to www in both cases.

function getCatalogSearch(index, query)
  local page = LIB("catalog").nextIndex(index)
  local url
  if getMode() == "fanfic" then
    url = M_BASE .. "search?keywords=" .. url_encode(query) .. "&type=fanfic&pageIndex=" .. tostring(page)
  else
    url = WWW_BASE .. "search?keywords=" .. url_encode(query) .. "&pageIndex=" .. tostring(page)
  end
  local r = http_get(url)
  if not r.success then return { items = {}, hasNext = false } end

  local items, add = newCollector()
  for _, li in ipairs(html_select(r.body, ".j_list_container li")) do
    local h3a = html_select_first(li.html, "h3 a")
    if h3a then
      local rs = html_select_first(li.html, ".g_star_num")
      add(h3a.text, h3a.href, pickCover(li.html, "a.g_thumb img"), rs and ratingFromText(rs.text))
    end
  end

  return { items = items, hasNext = #items >= FULL_PAGE }
end

-- ── Settings (OUTSIDE the catalog) ────────────────────────────────────────────
-- Shown as a gear next to this source in the catalog list. With two options
-- the app draws it as two buttons. It writes the preference directly (same
-- store as get_preference / set_preference), so the "Mode" filter inside and
-- this setting always show the same value.
-- Two settings:
--   * Mode       : Novels / Fanfic (also changed from the "Mode" filter).
--   * Tag search : Advanced (multiple tags, include/exclude and more filters)
--                  or Simple (one tag with a search field and order). Changed
--                  only here: it decides which filter panel opens with the
--                  catalog (the Simple one does not load the 660 chips).

function getSettingsSchema()
  return {
    {
      key     = PREF_MODE,
      type    = "select",
      label   = "Mode",
      current = getMode(),
      options = {
        { value = "novel",  label = "Novels" },
        { value = "fanfic", label = "Fanfic" },
      },
    },
    {
      key     = PREF_SEARCH,
      type    = "select",
      label   = "Tag search",
      current = getSearchType(),
      options = {
        { value = "simple",   label = "Simple" },
        { value = "advanced", label = "Advanced" },
      },
    },
  }
end

-- ── Filters (INSIDE the catalog) ──────────────────────────────────────────────
-- The app loads this list once when the catalog opens, so filters include all
-- five tag categories for either mode: changing "Mode" inside the panel works
-- immediately, without reopening the source. Only the order (relevant first)
-- and the novel-mode "(F)" marks depend on the mode saved at OPEN time.
-- Each tag category is a "tristate" filter: tap once to include the tag, twice
-- to exclude it.
-- getCatalogFiltered merges the include/exclude lists from the categories
-- before calling the API, because the API does not care which category a tag
-- came from.
--
-- With the "Tag search" setting on Simple, the panel is different and much
-- lighter: Mode, a tag field (tag_input: type and get partial-match
-- suggestions; free text is also accepted) and order buttons. It is a
-- different panel (not both together) so the 660 chips that search does not
-- need are not loaded.

-- Tag field suggestions: all labels from the lists, deduplicated and sorted
-- A-Z (the field filters by partial match and shows the first 10 in list
-- order: so "hare" shows Harem before No Harem). "value" is the real API tag
-- name in lowercase: the internal name when known ("weaktostrong" for "Weak
-- to Strong"), or the lowercase label. Computed once.
local _suggestions = nil

local function buildSuggestions()
  local list, seen = {}, {}
  for _, g in ipairs(TAG_ORDER_FANFIC) do
    for _, t in ipairs(TAG_GROUPS[g]) do
      local label = t[2]
      local value = NOVEL_TAG[t[1]] or cleanTagName((label:gsub(" %(%d+%)$", "")))
      if value ~= "" and not seen[value] then
        seen[value] = true
        table.insert(list, { value = value, label = label, key = label:lower(), novel = NOVEL_TAG[t[1]] ~= nil })
      end
    end
  end
  table.sort(list, function(a, b)
    if a.key ~= b.key then return a.key < b.key end
    return a.value < b.value
  end)
  -- same label for different tags ("No Harem" = noharem and no-harem): the
  -- second gets " (2)" so they can be told apart in the suggestion list
  local count = {}
  for _, s in ipairs(list) do
    count[s.key] = (count[s.key] or 0) + 1
    if count[s.key] > 1 then s.label = s.label .. " (" .. count[s.key] .. ")" end
  end
  return list
end

-- In novel mode, tags that do not exist in the novel list get " (F)" (Fanfic only).
local function tagSuggestions(novelMode)
  if not _suggestions then _suggestions = buildSuggestions() end
  local opts = {}
  for _, s in ipairs(_suggestions) do
    local label = s.label
    if novelMode and not s.novel then label = label .. " (F)" end
    table.insert(opts, { value = s.value, label = label })
  end
  return opts
end

function getFilterList()
  local mode = getMode()
  local novelMode = (mode == "novel")

  local modeFilter = {
    type         = "select",
    key          = "mode",
    label        = novelMode and "Mode (in Novel mode, tags marked (F) are Fanfic-only)" or "Mode",
    defaultValue = mode,
    options = {
      { value = "novel",  label = "Novels" },
      { value = "fanfic", label = "Fanfic" },
    }
  }

  -- SIMPLE search: light panel with tag field and order
  if getSearchType() == "simple" then
    return {
      modeFilter,
      {
        type        = "tag_input",
        key         = "tag",
        label       = "Tag — type to search (one tag: the last one added is used)",
        options     = tagSuggestions(novelMode),
        allowCustom = true,
      },
      {
        type         = "select",
        key          = "sort",
        label        = "Sort by",
        defaultValue = "popular",
        options = {
          { value = "popular",     label = "Popular"     },
          { value = "updated",     label = "Last update" },
          { value = "collections", label = "Collection"  },
        }
      },
    }
  end

  local list = {
    modeFilter,
    {
      type         = "select",
      key          = "sort",
      label        = "Sort by (Recommended and Rating: without tags only)",
      defaultValue = "popular",
      options = {
        { value = "popular",     label = "Popular"          },
        { value = "recommended", label = "Recommended"      },
        { value = "collections", label = "Most Collections" },
        { value = "rating",      label = "Rating"           },
        { value = "updated",     label = "Time Updated"     },
      }
    },
    {
      type         = "select",
      key          = "status",
      label        = "Status",
      defaultValue = "0",
      options = {
        { value = "0", label = "All"       },
        { value = "2", label = "Completed" },
        { value = "1", label = "Ongoing"   },
      }
    },
    {
      type         = "select",
      key          = "sex",
      label        = "Audience (with tags, only this audience is searched; Novel genres use it too)",
      defaultValue = "1",
      options = {
        { value = "1", label = "Male — More Fantasy"   },
        { value = "2", label = "Female — More Romance" },
      }
    },
  }

  local novelOnly = {
    {
      type         = "select",
      key          = "chapters",
      label        = "Chapters (Novel mode, advanced search)",
      defaultValue = "0",
      options = {
        { value = "0", label = "Any"        },
        { value = "1", label = "Under 300"  },
        { value = "2", label = "300 – 1000" },
        { value = "3", label = "Over 1000"  },
      }
    },
    {
      type         = "select",
      key          = "genres_male",
      label        = "Male genres (Novel mode, without tags)",
      defaultValue = "all",
      options      = listOptions(MALE_GENRES, "all"),
    },
    {
      type         = "select",
      key          = "genres_female",
      label        = "Female genres (Novel mode, without tags)",
      defaultValue = "all",
      options      = listOptions(FEMALE_GENRES, "all"),
    },
    {
      type         = "select",
      key          = "type",
      label        = "Content type (Novel mode, without tags)",
      defaultValue = "0",
      options = {
        { value = "0", label = "All"                       },
        { value = "1", label = "Translate"                 },
        { value = "2", label = "Original"                  },
        { value = "3", label = "MTL (Machine Translation)" },
      }
    },
  }

  local fanficOnly = {
    {
      type         = "select",
      key          = "category",
      label        = "Fanfic category (Fanfic mode, without tags)",
      defaultValue = "0",
      options      = listOptions(FANFIC_CATEGORIES, "0"),
    },
  }

  -- fields for the saved mode first
  local first, second = fanficOnly, novelOnly
  if novelMode then first, second = novelOnly, fanficOnly end
  for _, f in ipairs(first) do table.insert(list, f) end
  for _, f in ipairs(second) do table.insert(list, f) end

  for _, g in ipairs(novelMode and TAG_ORDER_NOVEL or TAG_ORDER_FANFIC) do
    table.insert(list, {
      type    = "tristate",
      key     = "tags_" .. g,
      label   = tagTitle(g, novelMode),
      options = tagOptions(g, novelMode),
    })
  end

  return list
end

-- ── Catalog with filters ──────────────────────────────────────────────────────
-- The mode comes from the "Mode" filter (if missing/unknown, from the saved
-- one). If it differs from the saved mode, save it with set_preference so the
-- initial catalog, search and next panel opening follow a change made inside.
--
-- If the "Tag search" setting is Simple, ALL of the below is skipped: it goes
-- to simpleCatalog (one tag with getTagBookList, or general catalog if no
-- tag). With Advanced, these are the paths.
--
-- Paths by selection (each API numbers "orderBy" its own way):
--   * WITH included/excluded tags -> get-search-list (categoryType 1 or 4).
--     It only offers Popular / Most collections / Time updated; "Recommended"
--     and "Rating" do not exist there and are changed to Popular. Uses audience
--     (sex), status and —novel only— chapter count; ignores genre, type and
--     category. In novel, if the API fails and there is at least one included
--     tag, fallback: page of the first included tag (/tags/{tag}-novel), which
--     does not support multiple tags, exclusions or chapters.
--   * Novel mode, NO tags but chapter filter -> try get-search-list without
--     tags (the advanced search page is the only place with that filter). If
--     the API does not accept an empty tag list (fails or first page empty),
--     continue with the paths below and ignore the chapter filter.
--   * Fanfic mode, NO tags -> categoryAjax with the selected subcategory
--     (fallback: HTML).
--   * Novel mode, NO tags -> categoryAjax (all) or, with genre or type, the
--     HTML page /stories/novel[-{genre}-{audience}].
-- Status (bookStatus: 0 all, 2 completed, 1 ongoing) works everywhere.

function getCatalogFiltered(index, filters)
  local page = LIB("catalog").nextIndex(index)

  -- mode (changed from inside)
  local mode = tostring(filters["mode"] or "")
  if mode ~= "novel" and mode ~= "fanfic" then mode = getMode() end
  if mode ~= getMode() then
    set_preference(PREF_MODE, mode)
    log_info("webnovel: mode changed to '" .. mode .. "' from filter")
  end

  -- SIMPLE search ("Tag search" setting outside): one tag + order; ignores
  -- all other filters
  if getSearchType() == "simple" then
    return simpleCatalog(mode, page, filters)
  end

  -- audience: 1 = male, 2 = female (called "sex" in get-search-list)
  local sex = tostring(filters["sex"] or "1")
  if sex ~= "2" then sex = "1" end

  local function mergeAll(suffix)
    local out = {}
    for _, cat in ipairs(TAG_ORDER_FANFIC) do
      local arr = filters["tags_" .. cat .. suffix] or {}
      for _, v in ipairs(arr) do
        v = tostring(v)
        if v:match("^%d+$") then table.insert(out, v) end
      end
    end
    return out
  end
  local tagsInc = mergeAll("_included")
  local tagsExc = mergeAll("_excluded")

  -- numeric / known values (go directly into the URL)
  local status = tostring(filters["status"] or "0")
  if not status:match("^%d+$") then status = "0" end

  -- neutral sort key; an old/unknown value falls to Popular
  local sortKey = tostring(filters["sort"] or "popular")
  sortKey = LEGACY_SORT[sortKey] or sortKey
  if not CATEGORY_ORDER[sortKey] then sortKey = "popular" end

  -- chapter count: only exists in advanced novel search
  local chapterNum = "0"
  if mode == "novel" then
    chapterNum = tostring(filters["chapters"] or "0")
    if not chapterNum:match("^[1-3]$") then chapterNum = "0" end
  end

  -- 1) Advanced search: with tags, or (novel only) without tags but with chapter filter
  local hasTags = (#tagsInc > 0 or #tagsExc > 0)
  if hasTags or chapterNum ~= "0" then
    local order = SEARCH_ORDER[sortKey]
    if not order then
      order = SEARCH_ORDER.popular
      log_info("webnovel[" .. mode .. "]: '" .. sortKey .. "' does not exist in advanced search; using Popular")
    end
    local res = fetchFilteredApi(mode, page, sex, tagsInc, tagsExc, status, order, chapterNum)

    if not res and (#tagsInc > MAX_TAGS or #tagsExc > MAX_TAGS) then
      log_info("webnovel[" .. mode .. "]: API rejected " .. #tagsInc .. " included tags / " .. #tagsExc
               .. " excluded; retrying with the first " .. MAX_TAGS .. " of each list")
      tagsInc, tagsExc = firstN(tagsInc, MAX_TAGS), firstN(tagsExc, MAX_TAGS)
      res = fetchFilteredApi(mode, page, sex, tagsInc, tagsExc, status, order, chapterNum)
    end

    if hasTags then
      -- with tags, get-search-list is the only source respecting them; an
      -- empty list means "no results" and is returned as is
      if res then return res end

      -- fallback only in novel: /tags/ page names are known only for its tags
      local slug = (mode == "novel" and #tagsInc > 0) and NOVEL_TAG[tagsInc[1]] or nil
      if slug then
        log_info("webnovel[novel]: get-search-list failed; falling back to /tags/" .. slug .. "-novel (one tag, no exclusions or chapters)")
        local r = http_get(WWW_BASE .. "tags/" .. slug .. "-novel?pageIndex=" .. tostring(page))
        if r.success then
          local items = parseTagPage(r.body)
          return { items = items, hasNext = #items >= FULL_PAGE }
        end
      end
      return { items = {}, hasNext = false }
    end

    -- chapters only: if the API does not accept "no tags" (fails or first page empty), ignore chapter filter
    if res and (#res.items > 0 or page > 1) then return res end
    log_info("webnovel[novel]: get-search-list without tags returned no data; ignoring chapter filter")
  end

  -- 2) Fanfic without tags: categoryAjax with subcategory. A valid empty list
  -- means "no results" (returned as is); only a real failure falls to HTML.
  if mode == "fanfic" then
    local category = tostring(filters["category"] or "0")
    if not category:match("^%d+$") then category = "0" end
    local res = fetchCategoryApi("fanfic", page, category, status, CATEGORY_ORDER[sortKey])
    if res then return res end
    log_info("webnovel[fanfic]: categoryAjax failed; using HTML page (order and category do not apply)")
    return fetchFanficHtml(page, status)
  end

  -- 3) Novel without tags: genre and content type
  local genre = tostring(filters[sex == "1" and "genres_male" or "genres_female"] or "all")
  if not (sex == "1" and MALE_SET or FEMALE_SET)[genre] then genre = "all" end
  local ctype = tostring(filters["type"] or "0")
  if not ctype:match("^[0-3]$") then ctype = "0" end

  if genre == "all" and ctype == "0" then
    local res = fetchCategoryApi("novel", page, "0", status, CATEGORY_ORDER[sortKey])
    if res and (#res.items > 0 or page > 1) then return res end
    log_info("webnovel[novel]: categoryAjax returned no data; using HTML fallback page")
  end

  local genrePath = "novel"
  if genre ~= "all" then
    genrePath = "novel-" .. genre .. "-" .. (sex == "1" and "male" or "female")
  end
  return fetchStoriesHtml(genrePath, page, CATEGORY_ORDER[sortKey], status, ctype)
end

-- ── Book details, chapters and text ───────────────────────────────────────────
-- Identical in both modes: a book page at /book/{slug}_{id} uses the same
-- template for a novel and a fanfic.

function getBookTitle(bookUrl)
  local body = fetchBookPage(bookUrl)
  if not body then return nil end
  local og = html_attr(body, "meta[property='og:title']", "content")
  if og ~= "" then return string_clean(og) end
  local h1 = html_select_first(body, "h1")
  if h1 then return string_clean(h1.text) end
  -- The page loaded but is not a book page: report instead of creating a book without a title.
  log_error("webnovel: book page has no title: " .. tostring(bookUrl))
  show_error("WebNovel", "The book page does not contain the expected title.")
  return nil
end

function getBookCoverImageUrl(bookUrl)
  local body = fetchBookPage(bookUrl)
  if not body then return nil end
  local og = html_attr(body, "meta[property='og:image']", "content")
  if og ~= "" then return absUrl(og) end
  return nil
end

function getBookDescription(bookUrl)
  local body = fetchBookPage(bookUrl)
  if not body then return nil end
  local meta = html_attr(body, "meta[name='description']", "content")
  if meta ~= "" then
    meta = regex_replace(meta, "(?i)^Read\\s+['\"]?.+?['\"]?\\s+Online\\s+for\\s+Free,\\s+written\\s+by\\s+the\\s+author\\s+.+?,\\s+This\\s+book\\s+is\\s+a\\s+\\w+\\s+Novel,\\s+covering\\s+.+?\\s+and\\s+the\\s+synopsis\\s+is:\\s*", "")
    -- fallback: if the exact regex did not match (e.g. "Sci-Fi Novel",
    -- two-word genres), cut everything up to "the synopsis is:" only when the
    -- text starts with "Read" and that phrase appears in the first 300 chars
    meta = regex_replace(meta, "(?is)^Read\\s.{0,300}?synopsis\\s+is:\\s*", "")
    meta = string_trim(meta)
    if meta == "" then return nil end
    return meta
  end
  return nil
end

function getBookGenres(bookUrl)
  local body = fetchBookPage(bookUrl)
  if not body then return {} end
  -- Trim and dedupe while keeping site order (shared meta lib).
  return LIB("meta").collectGenres(html_select(body, ".m-tags a, .book-info a[href*='/tags/']"))
end

-- ── Rating ────────────────────────────────────────────────────────────────────

function getBookRating(bookUrl)
  local body = fetchBookPage(bookUrl)
  if not body then return nil end
  local strong = html_select_first(body, "._score strong")
  if strong then
    local v = string_clean(strong.text)
    if v ~= "" then return v end
    return nil
  end
  -- JSON-LD AggregateRating. Lua pattern: the engine's regex_match returns the
  -- complete match, not the capture group.
  local v = body:match('"aggregateRating"%s*:%s*{[^}]-"ratingValue"%s*:%s*"?([%d%.]+)')
  if v and v ~= "" then return v end
  return nil
end

-- ── Chapter list ──────────────────────────────────────────────────────────────

function getChapterList(bookUrl)
  local catalogUrl = cleanBookUrl(bookUrl) .. "/catalog"
  local r = http_get(catalogUrl)
  if not r.success then
    log_error("webnovel: getChapterList HTTP " .. tostring(r.code) .. " at " .. catalogUrl)
    return nil
  end

  local chapters, seen = {}, {}
  for _, li in ipairs(html_select(r.body, ".content-list li")) do
    local a = html_select_first(li.html, "a[href]")
    if a then
      local href = a.href or ""
      local title = a.title or ""
      if href ~= "" and title ~= "" then
        local url = absUrl(href)
        if not seen[url] then
          seen[url] = true
          local isLocked = html_select_first(li.html, "svg") ~= nil
          if isLocked then
            title = title .. " 🔒"
          end
          table.insert(chapters, {
            title = string_clean(title),
            url   = url,
          })
        end
      end
    end
  end

  -- An empty list is almost always an abnormal response (security check,
  -- error served as 200): returning it could make the app save the book as
  -- "no chapters".
  if #chapters == 0 then
    log_error("webnovel: 0 chapters at " .. catalogUrl .. " (body=" .. #r.body .. " bytes)")
    show_error("WebNovel", "The chapter list is empty; the page may have changed or failed to load.")
    return nil
  end
  return chapters
end

-- Fingerprint = chapter count + URL of the last chapter. Uses direct http_get
-- (never a cache) so updates are noticed.
function getChapterListHash(bookUrl)
  local r = http_get(cleanBookUrl(bookUrl) .. "/catalog")
  if not r.success then return nil end
  local lis = html_select(r.body, ".content-list li")
  if #lis == 0 then return nil end
  local lastA = html_select_first(lis[#lis].html, "a[href]")
  if not lastA then return nil end
  return tostring(#lis) .. "|" .. absUrl(lastA.href)
end

-- ── Chapter text ──────────────────────────────────────────────────────────────

-- Chapters marked 🔒 in the list are paid: the page may arrive without the text.
local LOCKED_HINT = " Chapters marked 🔒 in the list are paid."

function getChapterText(html, url)
  if not html or html == "" then
    show_error("WebNovel", "The site returned an empty chapter page.", url)
    return ""
  end
  local cleaned = html_remove(html, "script", "style", ".para-comment", "nav", "header", "footer")
  local el = html_select_first(cleaned, ".cha-words")
  if not el then
    log_error("webnovel: chapter text container missing: " .. tostring(url))
    show_error("WebNovel", "The chapter page does not contain the chapter text. It may be paid or locked, or the page layout changed." .. LOCKED_HINT, url)
    return ""
  end
  local text = applyStandardContentTransforms(html_text(el.html))
  if text == "" then
    log_error("webnovel: empty chapter text: " .. tostring(url))
    show_error("WebNovel", "The chapter page does not contain the chapter text. It may be paid or locked, or the page layout changed." .. LOCKED_HINT, url)
    return ""
  end
  return text
end
