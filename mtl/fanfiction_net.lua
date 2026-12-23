-- FanFiction.net — plugin for MiruTime (app 1.0.7)
--
-- "Advanced search" plugin options:
--   * Search by Fandom  : browse a fandom, All Crossovers or a two-fandom crossover.
--   * Search Advanced   : keyword search of the website.
-- The plugin cover is the mobile version "Just In".

id             = "fanfiction_net"
name           = "FanFiction.net"
version        = "1.0.0"
language       = "mtl"
icon           = "https://raw.githubusercontent.com/HnDK0/external-sources/refs/heads/v2/icons/fanfiction_net.png"
charset        = "UTF-8"
search_filters = true

-- The first assignment of baseUrl receives the URL set by the user in the app.
baseUrl = "https://www.fanfiction.net/"
referer = baseUrl

local SITE   = (string.gsub(baseUrl, "/*$", "")) .. "/"
local MOBILE = (string.gsub(SITE, "://www%.", "://m.", 1))

-- Old builds ship no require_lib: keep the plugin loadable and fail with a
-- visible message on the first call instead. Shared libs load lazily.
local _libs
local function LIB(id)
  if type(require_lib) ~= "function" then
    show_error("Requires NoveLA update", "This plugin needs the shared libraries")
    error("Requires NoveLA update (require_lib)", 0)
  end
  _libs = _libs or {}
  if not _libs[id] then
    local ok, res = pcall(require_lib, id)
    if not ok or type(res) ~= "table" then
      show_error("Shared library error", "Could not load shared library \"" .. id .. "\": " .. tostring(res))
      error("Could not load shared library \"" .. id .. "\"", 0)
    end
    _libs[id] = res
  end
  return _libs[id]
end

local function absUrl(href)
  return LIB("urls").absUrl(baseUrl, href)
end

local function url_encode(s)
  return LIB("catalog").urlEncode(s)
end

-- ===================================================================
-- Filter options (codes taken from the website itself)
-- ===================================================================

local GENRES = {
  { "6", "Adventure" }, { "10", "Angst" }, { "18", "Crime" }, { "4", "Drama" },
  { "19", "Family" }, { "14", "Fantasy" }, { "21", "Friendship" }, { "1", "General" },
  { "8", "Horror" }, { "3", "Humor" }, { "20", "Hurt/Comfort" }, { "7", "Mystery" },
  { "9", "Parody" }, { "5", "Poetry" }, { "2", "Romance" }, { "13", "Sci-Fi" },
  { "15", "Spiritual" }, { "11", "Supernatural" }, { "12", "Suspense" },
  { "16", "Tragedy" }, { "17", "Western" },
}
local GENRE_NAMES = {}
for _, g in ipairs(GENRES) do GENRE_NAMES[g[2]] = true end

local LANGUAGES = {
  { "1", "English" }, { "2", "Español" }, { "8", "Português" }, { "3", "Français" },
  { "11", "Italiano" }, { "4", "Deutsch" }, { "32", "Bahasa Indonesia" },
  { "7", "Nederlands" }, { "13", "Język polski" }, { "10", "Русский" },
  { "5", "中文" }, { "6", "日本語" }, { "36", "한국어" }, { "45", "Afrikaans" },
  { "42", "Bahasa Melayu" }, { "34", "Català" }, { "19", "Dansk" }, { "41", "Eesti" },
  { "22", "Esperanto" }, { "21", "Filipino" }, { "33", "Hrvatski jezik" },
  { "35", "Lingua Latina" }, { "14", "Magyar" }, { "18", "Norsk" }, { "27", "Română" },
  { "43", "Slovenčina" }, { "20", "Suomi" }, { "17", "Svenska" }, { "37", "Tiếng Việt" },
  { "30", "Türkçe" }, { "40", "Íslenska" }, { "31", "Čeština" }, { "26", "Ελληνικά" },
  { "12", "Български" }, { "44", "Українська" }, { "29", "Српски" }, { "15", "עברית" },
  { "16", "العربية" }, { "25", "فارسی" }, { "23", "हिंदी" }, { "24", "ਪੰਜਾਬੀ" },
  { "38", "ภาษาไทย" },
}

local SORT_BROWSE = {
  { "1", "Updated" }, { "2", "Published" }, { "3", "Reviews" },
  { "4", "Favorites" }, { "5", "Follows" },
}
local TIME_RANGE = {
  { "0", "All" },
  { "1", "Updated: 24 hours" }, { "2", "Updated: 1 week" },
  { "3", "Updated: 1 month" }, { "4", "Updated: 6 months" },
  { "5", "Updated: 1 year" },
  { "11", "Published: 24 hours" }, { "12", "Published: 1 week" },
  { "13", "Published: 1 month" }, { "14", "Published: 6 months" },
  { "15", "Published: 1 year" },
}
local RATING_BROWSE = {
  { "10", "All (K → M)" }, { "103", "K → T (what the website uses)" },
  { "102", "K → K+" }, { "1", "K" }, { "2", "K+" }, { "3", "T" }, { "4", "M" },
}
local LENGTH = {
  { "0", "Any" }, { "11", "Under 1K" }, { "51", "Under 5K" },
  { "1", "Over 1K" }, { "5", "Over 5K" }, { "10", "Over 10K" },
  { "20", "Over 20K" }, { "40", "Over 40K" }, { "60", "Over 60K" },
  { "100", "Over 100K" },
}
local STATUS = { { "0", "All" }, { "1", "In Progress" }, { "2", "Complete" } }

local SORT_SEARCH = {
  { "0", "Relevance" }, { "dateupdate", "Updated" }, { "datesubmit", "Published" },
}
local MATCH = { { "any", "All" }, { "title", "Title only" }, { "summary", "Summary only" } }
local FORMAT = { { "0", "All" }, { "1", "Crossovers only" }, { "2", "No crossovers" } }
local SECTIONS = {
  { "0", "All" }, { "201", "Anime/Manga" }, { "202", "Books" }, { "203", "Cartoons" },
  { "204", "Comics" }, { "209", "Games" }, { "211", "Misc" }, { "205", "Movies" },
  { "207", "Plays" }, { "208", "TV" },
}
local CENSOR = {
  { "0", "All" }, { "103", "K → T" }, { "1", "K" }, { "2", "K+" }, { "3", "T" }, { "4", "M" },
}
local WORDS = {
  { "0", "Any" }, { "1", "Under 1K" }, { "2", "Under 5K" },
  { "3", "5K or more" }, { "4", "10K or more" }, { "5", "30K or more" },
  { "6", "50K or more" }, { "7", "150K or more" }, { "8", "300K or more" },
}

-- Language name shown by the website -> ISO code for the app.
local ISO = {
  ["english"] = "en", ["spanish"] = "es", ["español"] = "es", ["french"] = "fr",
  ["français"] = "fr", ["german"] = "de", ["deutsch"] = "de", ["portuguese"] = "pt",
  ["português"] = "pt", ["italian"] = "it", ["italiano"] = "it", ["indonesian"] = "id",
  ["bahasa indonesia"] = "id", ["malay"] = "ms", ["catalan"] = "ca", ["danish"] = "da",
  ["estonian"] = "et", ["esperanto"] = "eo", ["filipino"] = "fil", ["croatian"] = "hr",
  ["latin"] = "la", ["hungarian"] = "hu", ["dutch"] = "nl", ["norwegian"] = "no",
  ["polish"] = "pl", ["romanian"] = "ro", ["slovak"] = "sk", ["finnish"] = "fi",
  ["swedish"] = "sv", ["vietnamese"] = "vi", ["turkish"] = "tr", ["icelandic"] = "is",
  ["czech"] = "cs", ["greek"] = "el", ["bulgarian"] = "bg", ["russian"] = "ru",
  ["ukrainian"] = "uk", ["serbian"] = "sr", ["hebrew"] = "he", ["arabic"] = "ar",
  ["farsi"] = "fa", ["persian"] = "fa", ["hindi"] = "hi", ["punjabi"] = "pa",
  ["thai"] = "th", ["chinese"] = "zh", ["japanese"] = "ja", ["korean"] = "ko",
}

-- ===================================================================
-- Utilidades
-- ===================================================================

local function trim(s)
  return (string.gsub(s or "", "^%s*(.-)%s*$", "%1"))
end

-- Comparable text: lowercase, without punctuation or common accents.
local function norm(s)
  s = s or ""
  s = string.gsub(s, "é", "e")
  s = string.gsub(s, "É", "e")
  s = string.gsub(s, "ō", "o")
  s = string.gsub(s, "Ō", "o")
  s = string.gsub(s, "ū", "u")
  s = string.lower(s)
  s = string.gsub(s, "[%p%s]+", " ")
  return trim(s)
end

-- The app passes a filter as text or as a list depending on its type.
local function fstr(filters, key, default)
  local v = filters and filters[key]
  if type(v) == "table" then v = v[1] end
  if v == nil then return default end
  v = trim(tostring(v))
  if v == "" then return default end
  return v
end

local function flist(filters, key)
  local out = {}
  local v = filters and (filters[key .. "_included"] or filters[key])
  if v == nil then return out end
  if type(v) ~= "table" then v = { v } end
  for _, x in ipairs(v) do
    local s = trim(tostring(x))
    if s ~= "" then out[#out + 1] = s end
  end
  return out
end

local function allowed(value, list, default)
  for _, o in ipairs(list) do
    if o[1] == value then return value end
  end
  return default
end

local function options(list, first_value, first_label)
  local out = {}
  if first_value then out[#out + 1] = { value = first_value, label = first_label } end
  for _, o in ipairs(list) do out[#out + 1] = { value = o[1], label = o[2] } end
  return out
end

local function fail(message, url)
  show_error("FanFiction.net", message, url)
end

local function empty_page()
  return { items = {}, hasNext = false }
end

local function fetch(url)
  local r = http_get(url)
  if r and r.success and r.body and r.body ~= "" then return r.body, r end
  return nil, r
end

-- The website responds 200 with a "FanFiction.Net Error Type N" page.
local function site_error(body)
  return string.match(body, "gui_normal['\"]?>%s*FanFiction%.Net Error Type%s*(%d*)")
end

local function check_site_error(body, url)
  local n = site_error(body)
  if not n then return false end
  fail("The website returned its error page (Error Type " .. n .. "). Try again in a moment.", url)
  return true
end

local function cover_url(src)
  local image = src and string.match(absUrl(src), "/image/(%d+)/")
  if not image then return nil end
  return SITE .. "image/" .. image .. "/180/"
end

local function date_from_epoch(sec)
  sec = tonumber(sec)
  if not sec then return nil end
  local z = math.floor(sec / 86400) + 719468
  local era = math.floor(z / 146097)
  local doe = z - era * 146097
  local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524)
    - math.floor(doe / 146096)) / 365)
  local y = yoe + era * 400
  local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
  local mp = math.floor((5 * doy + 2) / 153)
  local d = doy - math.floor((153 * mp + 2) / 5) + 1
  local m = mp < 10 and mp + 3 or mp - 9
  if m <= 2 then y = y + 1 end
  return string.format("%04d-%02d-%02d", y, m, d)
end

-- Clean text of an HTML fragment (decodes entities and strips tags).
local function text_of(fragment)
  local el = html_select_first("<div id=\"ffnx\">" .. fragment .. "</div>", "#ffnx")
  if not el then return "" end
  return trim(el.text)
end

-- ===================================================================
-- Fandoms (category|id|slug|name), sorted by popularity
-- ===================================================================

local FANDOM_DATA = [==[
book|224|Harry-Potter|
anime|1402|Naruto|
movie|9786|Avengers|Avengers (Movie)
book|2458|Twilight|
book|2622|Percy-Jackson-and-the-Olympians|
tv|21|Doctor-Who|
anime|436|Inuyasha|
anime|3616|Hetalia|
tv|2237|Supernatural|
anime|10833|RWBY|
game|80|Pok%C3%A9mon|Pokemon
tv|13|Buffy-The-Vampire-Slayer|Buffy: The Vampire Slayer
anime|1758|Bleach|
movie|10112|Rise-of-the-Guardians|
misc|29|X-overs|X-overs
anime|11973|My-Hero-Academia|
cartoon|621|My-Little-Pony|
anime|9502|High-School-DxD|
anime|2924|Fairy-Tail|
anime|920|Yu-Gi-Oh|Yu-Gi-Oh
movie|8|Star-Wars|Star Wars (Movie)
movie|10896|Frozen|
game|253|Sonic-the-Hedgehog|
anime|83|Dragon-Ball-Z|
tv|7190|Sherlock|
anime|2746|Fate-stay-night|Fate/stay night
game|1548|Kingdom-Hearts|
cartoon|1776|Danny-Phantom|
anime|1703|Fullmetal-Alchemist|
tv|5587|Vampire-Diaries|Vampire Diaries (TV)
movie|6524|How-to-Train-Your-Dragon|
anime|257|Digimon|
anime|39|Sailor-Moon|
anime|1434|One-Piece|
comic|76|Spider-Man|Spider-Man
misc|545|Anime-X-overs|Anime X-overs
anime|328|Gundam-Wing-AC|Gundam Wing/AC
book|382|Lord-of-the-Rings|
game|2927|Mass-Effect|
game|1342|Halo|
comic|50|Batman|Batman (Comic)
anime|1977|Death-Note|
anime|2734|Katekyo-Hitman-Reborn|Katekyo Hitman Reborn!
comic|357|Marvel|
book|3390|Hunger-Games|
tv|4947|Glee|
cartoon|2002|Avatar-Last-Airbender|Avatar: Last Airbender
tv|68|Stargate-SG-1|Stargate: SG-1
anime|9742|Attack-on-Titan|
tv|1668|NCIS|
cartoon|7803|Young-Justice|Young Justice (Cartoon)
movie|8282|Thor|Thor (Movie)
game|123|Legend-of-Zelda|
cartoon|2464|Ben-10|
game|347|Mario|
cartoon|1639|Teen-Titans|Teen Titans (Cartoon)
anime|407|Card-Captor-Sakura|
tv|2362|Criminal-Minds|
tv|2784|Kamen-Rider-Series|
cartoon|65|Transformers-Beast-Wars|Transformers/Beast Wars
game|527|Final-Fantasy-VII|
anime|512|Yu-Yu-Hakusho|
anime|93|Ranma|
game|762|Warhammer|
anime|5846|Kuroko-s-Basketball|Kuroko's Basketball
comic|1681|Justice-League|
anime|1546|Prince-of-Tennis|
tv|8324|Game-of-Thrones|
tv|9086|Once-Upon-a-Time|
cartoon|10009|Gravity-Falls|
anime|2480|Ouran-High-School-Host-Club|
game|2508|Elder-Scrolls-series|
tv|74|Power-Rangers|
anime|3164|Black-Butler|
anime|1460|Beyblade|
tv|821|Flash|Flash (TV)
comic|62|DC-Superheroes|
anime|2999|Soul-Eater|
tv|2789|Torchwood|
game|1130|Super-Smash-Brothers|
anime|2047|D-Gray-Man|D.Gray-Man
anime|694|Saint-Seiya|
tv|2971|Wizards-of-Waverly-Place|
tv|10073|Arrow|
tv|8413|Teen-Wolf|
game|3990|Persona-Series|
book|2147|Maximum-Ride|
cartoon|3007|Total-Drama-series|
movie|3006|Camp-Rock|
anime|1348|Fruits-Basket|
game|12585|Undertale|
cartoon|13035|Loud-House|
comic|28|X-Men|X-Men (Comic)
cartoon|12520|Miraculous-Tales-of-Ladybug-Cat-Noir|Miraculous: Tales of Ladybug & Cat Noir
misc|552|Cartoon-X-overs|Cartoon X-overs
tv|3301|Merlin|
movie|7755|Tangled|
movie|8810|Captain-America|Captain America (Movie)
anime|355|Rurouni-Kenshin|
anime|2762|Familiar-of-Zero|
misc|546|Game-X-overs|Game X-overs
book|10867|Worm|
book|3057|Shadowhunter-Chronicles|
tv|1303|Smallville|
tv|255|Angel-1999|Angel, 1999
game|1337|Devil-May-Cry|
game|11693|Five-Nights-at-Freddy-s|Five Nights at Freddy's
anime|8665|Sword-Art-Online|
cartoon|9748|Legend-of-Korra|
movie|448|Godzilla|
game|2928|Assassin-s-Creed|Assassin's Creed
tv|95|Charmed|
anime|2755|Code-Geass|
game|725|Fallout|
anime|3136|Rosario-Vampire|Rosario + Vampire
game|1604|Fire-Emblem|
movie|721|X-Men-The-Movie|X-Men: The Movie
tv|10883|Originals|
cartoon|10970|Steven-Universe|
misc|698|Misc-Movies|Misc. Movies
misc|162|Misc-Games|Misc. Games
misc|1987|Misc-Tv-Shows|Misc. Tv Shows
anime|885|Detective-Conan-Case-Closed|Detective Conan/Case Closed
tv|1833|Stargate-Atlantis|Stargate: Atlantis
book|4254|A-Song-of-Ice-and-Fire|
tv|10879|Agents-of-S-H-I-E-L-D|Agents of S.H.I.E.L.D.
tv|7763|Walking-Dead|Walking Dead (TV)
anime|2114|Gakuen-Alice|
book|3651|Hobbit|
misc|183|Misc-Books|Misc. Books
comic|4834|Deadpool|
tv|12334|Supergirl|Supergirl (TV)
book|2297|Warriors|
cartoon|716|X-Men-Evolution|X-Men: Evolution
anime|2698|Vampire-Knight|
tv|2499|Hannah-Montana|
comic|1353|Avengers|Avengers (Comic)
game|118|Resident-Evil|
anime|2387|Yu-Gi-Oh-GX|Yu-Gi-Oh GX
anime|119|Evangelion|
misc|6282|Web-Shows|
movie|3283|Transformers|
movie|10002|Brave-2012|Brave, 2012
anime|1356|Hellsing|
game|3405|Touhou-Project|
book|1043|Chronicles-of-Narnia|
tv|872|Law-and-Order-SVU|Law and Order: SVU
misc|230|Wrestling|
anime|2832|JoJo-s-Bizarre-Adventure|JoJo's Bizarre Adventure
anime|10352|Haikyu|
cartoon|4085|Star-Wars-The-Clone-Wars|Star Wars: The Clone Wars
anime|8107|Puella-Magi-Madoka-Magica|
anime|2995|Shugo-Chara|Shugo Chara!
movie|4863|Star-Trek-2009|Star Trek: 2009
anime|1344|Shaman-King|
misc|36|Misc-Anime-Manga|Misc. Anime/Manga
cartoon|14626|Hazbin-Hotel|
misc|3805|Vocaloid|
tv|7|StarTrek-The-Next-Generation|StarTrek: The Next Generation
book|6725|Kane-Chronicles|
cartoon|1364|SpongeBob-SquarePants|
cartoon|1916|Winx-Club|
game|3121|Final-Fantasy-XIII|
cartoon|366|Disney|
game|5716|Dragon-Age|
anime|3101|Yu-Gi-Oh-5D-s|Yu-Gi-Oh! 5D's
movie|1617|Pirates-of-the-Caribbean|
cartoon|1462|Kim-Possible|
tv|1536|Firefly|
game|7691|Minecraft|
anime|13344|Dragon-Ball-Super|
cartoon|85|Scooby-Doo|
comic|7879|Homestuck|
cartoon|8858|Teenage-Mutant-Ninja-Turtles|Teenage Mutant Ninja Turtles (Cartoon)
tv|31|Highlander-1992|Highlander, 1992
misc|64|Misc-Comics|Misc. Comics
tv|11359|100|
game|192|Mega-Man|
movie|72|Aliens-Predator|Aliens/Predator
game|1955|Star-Wars|Star Wars (Game)
tv|2312|Bones|
cartoon|3251|Phineas-and-Ferb|
anime|12493|Overlord-%E3%82%AA%E3%83%BC%E3%83%90%E3%83%BC%E3%83%AD%E3%83%BC%E3%83%89|Overlord/オーバーロード
cartoon|966|Ed-Edd-n-Eddy|Ed, Edd n Eddy
tv|6527|Victorious|
anime|11297|One-Punch-Man|
comic|703|Superman|Superman (Comic)
anime|11095|Akame-ga-Kiru|
book|1992|Inheritance-Cycle|
anime|11612|Is-It-Wrong-to-Try-to-Pick-Up-Girls-in-a-Dungeon|Is It Wrong to Try to Pick Up Girls in a Dungeon?
game|1035|Warcraft|
anime|6132|Durarara|Durarara!!
game|78|Mortal-Kombat|
anime|10705|Tokyo-Ghoul|
game|11559|Destiny|
misc|704|Misc-Cartoons|Misc. Cartoons
anime|14871|Jujutsu-Kaisen|
movie|2161|Batman-Begins-Dark-Knight|Batman Begins/Dark Knight
tv|1968|House-M-D|House, M.D.
anime|1741|Gundam-Seed|
tv|2898|iCarly|
cartoon|14714|Owl-House|
cartoon|15069|Helluva-Boss|
comic|771|Iron-Man|
anime|1008|Gravitation|
tv|4494|Castle|
tv|3942|Leverage|
movie|2965|Little-Mermaid|
misc|4062|Mythology|
misc|550|Book-X-overs|Book X-overs
anime|1442|Hunter-X-Hunter|
game|10129|Danganronpa|
anime|10771|Free-Iwatobi-Swim-Club|Free! - Iwatobi Swim Club
anime|2028|Tsubasa-Chronicle|
tv|18|StarTrek-The-Original-Series|StarTrek: The Original Series
cartoon|6590|Adventure-Time|
cartoon|951|Invader-Zim|
movie|11657|Big-Hero-6|
game|2847|Call-of-Duty|
anime|950|Saiyuki|
movie|59|Labyrinth|
game|4524|Prototype|
game|3076|Team-Fortress-2|
anime|7084|Inazuma-Eleven-%E3%82%A4%E3%83%8A%E3%82%BA%E3%83%9E%E3%82%A4%E3%83%AC%E3%83%96%E3%83%B3|Inazuma Eleven/イナズマイレブン
anime|2102|Negima-Magister-Negi-Magi|Negima! Magister Negi Magi
anime|14376|Demon-Slayer-Kimetsu-no-Yaiba|Demon Slayer: Kimetsu no Yaiba
anime|379|Weiss-Kreuz|
misc|383|Misc-Plays-Musicals|Misc. Plays/Musicals
cartoon|294|Powerpuff-Girls|
anime|8045|Blue-Exorcist|
tv|2085|Grey-s-Anatomy|Grey's Anatomy
cartoon|3409|Code-Lyoko|
anime|10343|Love-Live-series|Love Live! series
tv|5732|White-Collar|
anime|13033|Re-Zero|Re:Zero
tv|3154|True-Blood|
tv|1488|Super-Sentai-series|
anime|1718|Tokyo-Mew-Mew|
anime|13191|Yuri-on-Ice|Yuri!!! on Ice
cartoon|75|Ninja-Turtles|
tv|6953|Pretty-Little-Liars|
anime|3369|Sekirei|
game|2414|Ace-Attorney-series|
game|1171|Spyro-the-Dragon|
book|1244|Artemis-Fowl|
movie|1535|Jurassic-Park|Jurassic Park (Movie)
anime|10169|Assassination-Classroom|
movie|12814|Zootopia|
anime|3855|A-Certain-Magical-Index|
tv|1960|Battlestar-Galactica-2003|Battlestar Galactica: 2003
cartoon|12021|Star-Vs-The-Forces-of-Evil|Star Vs. The Forces of Evil
game|9310|Dark-Souls|
tv|2686|Heroes|
movie|1111|Lion-King|
game|11875|Overwatch|
misc|4005|Manhwa-Korean-Comics-%EB%A7%8C%ED%99%94|Manhwa/Korean Comics/만화
game|3075|Portal|
cartoon|1614|Lilo-Stitch|Lilo & Stitch (Cartoon)
game|14922|Genshin-Impact|
movie|124|James-Bond|
misc|9996|Red-vs-Blue|Red vs. Blue
tv|17|StarTrek-Voyager|StarTrek: Voyager
game|1116|Dungeons-and-Dragons|
book|1923|Alex-Rider|
game|6863|League-of-Legends|
anime|11759|Rising-of-the-Shield-Hero|
book|2489|Dresden-Files|
game|930|Doom|Doom (Game)
game|519|Banjo-Kazooie|Banjo-Kazooie
cartoon|5|South-Park|
cartoon|717|G-I-Joe|G. I. Joe
anime|12478|Gate-Jietai-Kare-no-Chi-nite-Kaku-Tatakeri|Gate - Jietai Kare no Chi nite, Kaku Tatakeri
game|480|Metal-Gear|
tv|5944|Big-Time-Rush|
anime|2732|Gintama|
game|584|Kirby|
tv|1663|One-Tree-Hill|
game|8439|Hyperdimension-Neptunia|
anime|356|Slayers|
book|8452|Divergent-Trilogy|
anime||Candy-Candy|
anime|3187|Highschool-of-the-Dead|
cartoon|9550|Ninjago|
anime|1859|Kyo-kara-Maoh|Kyo kara Maoh!
anime|350|Mysterious-Play|
book|3544|Vampire-Diaries|Vampire Diaries (Book)
game|554|Street-Fighter|
movie|1803|Beauty-and-the-Beast|
game|12234|Bloodborne|
movie|11662|Guardians-of-the-Galaxy|
anime|2448|Magical-Girl-Lyrical-Nanoha|
cartoon|1026|Fairly-OddParents|
anime||Mai-HiME|
cartoon|3|Simpsons|
anime|571|D-N-Angel|
game|361|StarCraft|
tv|11134|Chicago-PD|
anime|11406|Yu-Gi-Oh-Arc-V|Yu-Gi-Oh! Arc-V
game|764|Silent-Hill|
misc|551|Movie-X-overs|Movie X-overs
tv|1183|CSI|
game|2984|BioShock|
movie|12444|Descendants-2015|Descendants, 2015
tv|2802|Psych|
cartoon|836|Batman-the-Animated-Series|
anime|2495|Ghost-Hunt|
anime|4112|Pandora-Hearts|
anime|2805|Skip-Beat|Skip Beat!
tv|629|Gilmore-Girls|
misc|1366|Greek-Mythology|
book|14744|Fandom|
anime||Escaflowne|
misc|1096|Buffy-X-overs|Buffy X-overs
tv|1|X-Files|X-Files
movie|2461|High-School-Musical|
book|3204|Vampire-Academy|
tv|2921|Chuck|
tv|2977|Big-Bang-Theory|
anime|12824|KonoSuba-God-s-Blessing-on-This-Wonderful-World|KonoSuba: God's Blessing on This Wonderful World
misc|548|TV-X-overs|TV X-overs
movie|1142|Shrek|
tv|22|StarTrek-Other|StarTrek: Other
game|1088|Final-Fantasy-X|
anime|5513|Magic-Kaito|
anime|2038|Eyeshield-21|
book|2021|Gossip-Girl|
tv|4286|Sonny-with-a-Chance|
comic|3114|Green-Lantern|
cartoon|8645|Monster-High|
game|542|Metroid|
movie|1104|Nightmare-Before-Christmas|
book|1580|Silmarillion|
movie|2998|Kung-Fu-Panda|
tv|12796|Legends-of-Tomorrow|
game|526|Final-Fantasy-VIII|
anime|2172|xxxHOLiC|
anime|1572|Dragon-Ball|
tv|1686|CSI-Miami|CSI: Miami
movie|10153|Wreck-It-Ralph|Wreck-It Ralph
book|351|Discworld|
tv|12791|Lucifer|
movie|1921|Incredibles|
anime|10683|My-Teen-Romantic-Comedy-SNAFU|
movie|992|A-Nightmare-on-Elm-Street|
tv|4935|NCIS-Los-Angeles|NCIS: Los Angeles
anime|3004|Junj%C5%8D-Romantica|Junjo Romantica
anime|2820|Pretty-Cure|
cartoon|2118|Thomas-the-Tank-Engine|
game|513|Castlevania|
anime||Slam-Dunk|
cartoon|313|Looney-Tunes|
anime|8074|Infinite-Stratos|
tv|15012|Law-Order-Organized-Crime|Law & Order: Organized Crime
misc|12496|SCP-Foundation-Mythos|
movie|2783|Friday-the-13th|
cartoon|129|Family-Guy|
game|3122|Final-Fantasy-Versus-XIII|
cartoon|11795|Star-Wars-Rebels|
anime|697|Cowboy-Bebop|
movie|941|Terminator|
anime|616|Trigun|
game|5225|BlazBlue|
cartoon|13040|Voltron-Legendary-Defender|Voltron: Legendary Defender
cartoon|9816|Ultimate-Spider-Man|Ultimate Spider-Man
book|1816|Alice-in-Wonderland|Alice in Wonderland (Book)
anime|3224|Bakugan-Battle-Brawlers|
game|385|Star-Fox|
book|377|Sherlock-Holmes|Sherlock Holmes (Book)
tv|7500|Hawaii-Five-0|Hawaii Five-0
movie|10786|Pacific-Rim|
cartoon|2179|Batman|Batman (Cartoon)
cartoon|14455|Amphibia|
cartoon|2037|W-I-T-C-H|W.I.T.C.H.
game|2213|God-of-War|
cartoon|682|Animaniacs|
tv|12228|Daredevil|Daredevil (TV)
game|10156|Slender|
game|1196|Grand-Theft-Auto|
cartoon|16|Gargoyles|
cartoon|1346|Jackie-Chan-Adventures|
game|8719|Witcher|
anime|11132|Seven-Deadly-Sins-%E4%B8%83%E3%81%A4%E3%81%AE%E5%A4%A7%E7%BD%AA|Seven Deadly Sins/七つの大罪
cartoon|1815|Xiaolin-Showdown|
movie|817|Aladdin|
tv|467|Dark-Angel|
game|3530|Monster-Hunter|
anime|833|Yami-no-Matsuei|
anime|2735|Haruhi-Suzumiya-series|
anime|8390|Yu-Gi-Oh-ZEXAL|Yu-Gi-Oh! ZEXAL
tv|3016|H2O-Just-Add-Water|H2O: Just Add Water
anime|13072|Kuroinu-Kedakaki-Seijo-wa-Hakudaku-ni-Somaru|Kuroinu: Kedakaki Seijo wa Hakudaku ni Somaru
anime|4618|Metal-Fight-Beyblade|
tv|5241|Warehouse-13|
cartoon|11163|Rick-and-Morty|
book|632|His-Dark-Materials|
book|968|Phantom-of-the-Opera|Phantom of the Opera (Book)
cartoon|521|Rugrats-All-Grown-Up|Rugrats/All Grown Up!
tv|2121|Suite-Life-series|
anime|14040|That-Time-I-Got-Reincarnated-as-a-Slime|
cartoon|4672|Penguins-of-Madagascar|
tv|1930|CSI-New-York|CSI: New York
tv|7186|Rizzoli-Isles|Rizzoli & Isles
tv|3129|Sons-of-Anarchy|
anime|338|Tenchi-Muyo|
game|599|Half-Life|Half-Life
cartoon|7425|Regular-Show|
misc|86|Parodies-and-Spoofs|
anime|13260|Youjo-Senki-Saga-of-Tanya-the-Evil|Youjo Senki: Saga of Tanya the Evil
game|2989|Kid-Icarus|
anime|2793|Dragon-Ball-GT|
anime|2074|Elfen-Lied|
comic|271|Teen-Titans|Teen Titans (Comic)
game|438|Tomb-Raider|
tv|6492|House-of-Anubis|
movie|1615|Treasure-Planet|
book|54|Animorphs|
cartoon|1643|Totally-Spies|
cartoon|718|Batman-Beyond|
cartoon|2022|American-Dragon-Jake-Long|American Dragon: Jake Long
game|586|Tekken|
cartoon|10681|Ever-After-High|
movie|1201|Fast-and-the-Furious|
game|4993|inFAMOUS|
movie|3077|Addams-Family|Addams Family (Movie)
anime|10715|Date-A-Live|
anime|10946|Kill-la-Kill|
tv|13088|Stranger-Things-2016|Stranger Things, 2016
tv|2842|Ultraman|
anime|13092|Black-Clover|
movie|3420|Phantom-of-the-Opera|Phantom of the Opera (Movie)
anime|3961|To-Love-Ru|
play|2404|Wicked|
game|13210|Final-Fantasy-XV|
book|700|Bible|
anime|9199|Magi|
tv|10533|Hannibal|
game|2819|Higurashi-Umineko-series|Higurashi/Umineko series
comic|51|Sandman|
tv|4|StarTrek-Deep-Space-Nine|StarTrek: Deep Space Nine
game|3841|Left-4-Dead|
misc|630|Digimon-Pokemon|Digimon/Pokemon
game|12538|Fate-Grand-Order|Fate/Grand Order
game|1074|Megami-Tensei|
anime|2097|Loveless|
misc|3396|Radio-Dramas|
cartoon|1589|Codename-Kids-Next-Door|Codename: Kids Next Door
book|5763|Cthulhu-Mythos|
book|1182|Good-Omens|Good Omens (Book)
play|4493|Les-Mis%C3%A9rables|Les Miserables (Play)
cartoon|8528|Amazing-World-of-Gumball|
anime|10131|Campione|Campione!
cartoon|11485|PAW-Patrol|
comic|953|Garfield|
movie|6363|Alice-in-Wonderland-2010|Alice in Wonderland, 2010
tv|130|General-Hospital|
tv|3256|Mentalist|
play|212|Screenplays|
anime|262|Ronin-Warriors|
anime|1491|Spirited-Away|
game|5754|Borderlands|
game|592|Earthbound|
tv|9141|Austin-Ally|Austin & Ally
cartoon|7737|Avengers-Earth-s-Mightiest-Heroes|Avengers: Earth's Mightiest Heroes
tv|12|Babylon-5|
cartoon|10160|Randy-Cunningham-9th-Grade-Ninja|Randy Cunningham: 9th Grade Ninja
game|9880|Walking-Dead|Walking Dead (Game)
game|11106|Kantai-Collection|
game|1558|Animal-Crossing|
anime|2992|Demashitaa-Powerpuff-Girls-Z|Demashitaa! Powerpuff Girls Z
movie|5908|Avatar|
movie|648|Land-Before-Time|
game|10387|Warframe|
book|3445|Gallagher-Girls|
game|12294|Splatoon|
anime|2717|Black-Lagoon|
game|15398|Elden-Ring|
movie|3052|Peter-Pan|Peter Pan (Movie)
anime|3031|Gundam-00|
game|3168|Professor-Layton|
cartoon|1373|Jimmy-Neutron|
anime|10095|K|
anime|3940|Maid-Sama|Maid Sama!
tv|3429|Sarah-Jane-Adventures|
anime|1080|X-1999|X/1999
game|424|X-Com|X-Com
game|640|Command-Conquer|Command & Conquer
tv|26|Sentinel|
game|1835|Tales-of-Symphonia|
game|14700|Arknights|
book|3282|Skulduggery-Pleasant-series|
misc|577|Sailor-Moon-X-overs|Sailor Moon X-overs
game|1704|Sly-Cooper|
cartoon|10337|Sofia-the-First|
movie|176|Back-to-the-Future|
cartoon|1167|DuckTales|
anime|12843|Bungou-Stray-Dogs|
game|13727|Doki-Doki-Literature-Club|
anime|10435|Kagerou-Days|
tv|9721|Lab-Rats-2012|Lab Rats, 2012
movie|2066|Saw|
anime|3211|Anima|+Anima
anime|1349|Gundam-UC|
movie|853|Halloween|
cartoon|14242|She-Ra-and-the-Princesses-of-Power|She-Ra and the Princesses of Power
game|3023|World-Ends-With-You|
tv|2891|Primeval|
game|1689|Bionicle|
book|3624|Pride-and-Prejudice|
tv|9946|Chicago-Fire|
tv|9211|Grimm|
anime||FAKE|
movie|374|Pitch-Black-Chronicles-of-Riddick|Pitch Black/Chronicles of Riddick
game|2795|Okami|
anime|4709|K-ON|K-ON!
game|9515|Last-of-Us|
game|435|Soul-Calibur|
game|5520|Batman-Arkham-series|Batman: Arkham series
movie|13178|Doctor-Strange|
tv|2681|Eureka|
tv|47|Quantum-Leap|
movie|2524|Superman|Superman (Movie)
anime|784|Love-Hina|
book|13096|Pippi-Longstocking|
game|14226|Azur-Lane|
movie|177|Indiana-Jones|
book|6247|Maze-Runner-Trilogy|
cartoon|850|Space-Ghost|
anime|8178|Cardfight-Vanguard|Cardfight!! Vanguard
book|3064|House-of-Night|
movie|3715|Cinderella|Cinderella (Movie)
movie|7145|Inception|
tv|3148|Sanctuary|
game|11392|Titanfall|
game|14952|Cyberpunk-2077|
game|3424|Dead-Space|
tv|3124|Fringe|
cartoon|6686|Generator-Rex|
tv|1913|Lost|
game|1565|Magic-The-Gathering|Magic: The Gathering
book|10692|Wings-of-Fire|
movie|8820|Carrie|Carrie (Movie)
tv|269|Magnificent-Seven|
movie|305|Titanic|Titanic (Movie)
tv|2913|Dexter|
game|4473|Overlord|
comic|4478|Incredible-Hulk|
anime|1775|Wolf-s-Rain|Wolf's Rain
game|291|World-of-Darkness-series|
game|2716|Gears-of-War|
cartoon|1212|Alvin-and-the-Chipmunks|
anime|1172|Berserk|
game|3798|Dissidia-Final-Fantasy|Dissidia: Final Fantasy
anime|13491|Monster-Girl-Encyclopedia|
book|892|Fairy-Tales|
tv|8980|Person-of-Interest|
game|1898|Ratchet-and-Clank|
anime|2753|Lucky-Star|
cartoon|15110|Invincible|
game|6912|Nier|
tv|1985|Numb3rs|
cartoon|1307|Samurai-Jack|
anime|10825|Daily-Life-with-a-Monster-Girl|
anime||Get-Backers|
anime|508|Magic-Knight-Rayearth|
anime||Zoids|
movie|13211|Fantastic-Beasts-and-Where-to-Find-Them|
movie|1654|Underworld|
game|1093|American-McGee-s-Alice|American McGee's Alice
game|49|Final-Fantasy-I-VI|Final Fantasy I-VI
tv|263|Roswell|
anime|7775|Sekaiichi-Hatsukoi|
anime|7204|Black-Rock-Shooter|Black★Rock Shooter
comic|1762|Hellboy|
movie|1144|Toy-Story|
anime|14778|Chainsaw-Man|
movie|2948|Sweeney-Todd|Sweeney Todd (Movie)
movie|8388|x-men|x-men (Movie)
tv|10721|Girl-Meets-World|
game|9859|Skylanders|
cartoon|38|Daria|
cartoon|806|He-Man|He-Man
anime|1497|Hikaru-no-Go|
misc|5979|Norse-Mythology|
game|13391|Bendy-and-the-Ink-Machine|
book|4224|Coraline|
movie|12830|Suicide-Squad|
game|1869|Ace-Combat|
movie|15308|Encanto|
comic|57|Flash|Flash (Comic)
play|12708|Hamilton|
game|9908|Ice-Climber|
tv|12792|Shadowhunters|
game|660|Dead-or-Alive|
book|9671|Fifty-Shades-Trilogy|
comic|3147|Wonder-Woman|Wonder Woman (Comic)
movie|3051|Alice-in-Wonderland|Alice in Wonderland (Movie)
tv|14488|Boys|
movie|4789|Hunchback-of-Notre-Dame|Hunchback of Notre Dame (Movie)
game|653|Crash-Bandicoot|
tv|1500|Degrassi|
anime|2975|Kenichi-the-Mightiest-Disciple|
anime|501|Oh-My-Goddess|Oh My Goddess!
tv|46|Friends|
anime|3465|Gurren-Lagann|
movie|2667|Covenant|
game|572|Donkey-Kong-Country|
anime|1577|hack-SIGN|.hack/SIGN
game|15535|Honkai-Star-Rail|Honkai: Star Rail
anime|2816|Sgt-Frog|Sgt. Frog
anime|8857|Uta-no-Prince-sama|Uta no Prince-sama
movie|3936|Ghostbusters|
cartoon|488|Hey-Arnold|
comic|922|Peanuts|
tv|2919|How-I-Met-Your-Mother|
tv|2011|Veronica-Mars|
game|66|King-of-Fighters|
tv|236|Hogan-s-Heroes|Hogan's Heroes
movie|10079|Hotel-Transylvania|
anime|2739|Claymore|
movie|1954|Boondock-Saints|
cartoon|6445|Grim-Adventures-of-Billy-Mandy|Grim Adventures of Billy & Mandy
tv|1234|Thunderbirds|
movie|14128|Venom|
game|10577|Injustice|
game|12044|Life-is-Strange|
tv|1270|StarTrek-Enterprise|StarTrek: Enterprise
tv|12322|EXO-Next-Door|
game|1683|Final-Fantasy-X-2|Final Fantasy X-2
game|1511|Jak-and-Daxter|
tv|185|MacGyver|
misc|3448|ManHua-Chinese-Comics-%E6%BC%AB%E7%94%BB|ManHua/Chinese Comics/漫画
anime||La-Corda-D-Oro|La Corda D'Oro
game|10957|Senran-Kagura|
movie|12082|Inside-Out|
tv|8533|Kickin-It|Kickin' It
book|2596|Sookie-Stackhouse-Southern-Vampire-Mysteries|
cartoon|14938|Justice-League-Unlimited|
tv|13310|Riverdale|
anime|3162|Strike-Witches|
tv|10581|Broadchurch|
movie|10150|ParaNorman|
tv|10|Xena-Warrior-Princess|Xena: Warrior Princess
tv|9087|American-Horror-Story|
game|6076|Bayonetta|
book|1693|Darren-Shan-Saga-Cirque-du-Freak|Darren Shan Saga/Cirque du Freak
game|14227|Honkai-Impact-3rd|
movie|3649|Resident-Evil-series|
anime|10912|Danganronpa-The-Animation|Danganronpa: The Animation
book|3176|Ranger-s-Apprentice|Ranger's Apprentice
tv|2981|Terminator-Sarah-Connor-Chronicles|Terminator: Sarah Connor Chronicles
movie|1641|Wizard-of-Oz|
game|10100|Dishonored|
comic|2872|Ghost-Rider|Ghost Rider (Comic)
cartoon|517|Dexter-s-Laboratory|Dexter's Laboratory
book|254|Les-Miserables|Les Miserables (Book)
book|12601|Magnus-Chase-and-the-Gods-of-Asgard|
movie|447|Mummy|
game|1825|Disgaea|
cartoon|2853|Happy-Tree-Friends|
anime|2143|Princess-Tutu|
anime|11303|Seraph-of-the-End|
cartoon|1009|Sesame-Street|
anime||Utena|
anime||Yona-of-the-Dawn|
comic|266|Calvin-Hobbes|Calvin & Hobbes
movie|1903|Tron|
book|1284|Outsiders|
book|55|Peter-Pan|Peter Pan (Book)
tv|15583|House-of-the-Dragon|
tv|2912|Private-Practice|
comic|6137|Thor|Thor (Comic)
anime|10300|Girls-und-Panzer|
book|125|Hitchhiker-s-Guide-to-the-Galaxy|Hitchhiker's Guide to the Galaxy
tv|11997|Agent-Carter|
game|15028|Blue-Archive|
tv|9108|Jessie|
tv|7531|Lost-Girl|
movie|4287|Sleeping-Beauty|
movie|10105|Pitch-Perfect|
tv|12691|Chicago-Med|
tv|4636|Muppet-Show|
anime|10161|Senki-Zesshou-Symphogear|
game|3883|Uncharted-series|
book|1239|A-Series-of-Unfortunate-Events|
anime||Ace-of-Diamond|
anime|2494|Blood|Blood+
anime|11037|Diabolik-Lovers|
anime||Dr-Stone|Dr. Stone
tv|5649|Stargate-Universe|Stargate: Universe
movie|2058|Batman-1989|Batman, 1989
movie|5009|Sherlock-Holmes|Sherlock Holmes (Movie)
game|427|Diablo|
comic|3276|Watchmen|
book|3259|39-Clues|
game|6097|Darksiders|
movie|315|Mulan|
anime|6680|Angel-Beats|Angel Beats!
movie|13878|Black-Panther|
movie|13743|Coco|
tv|7621|Downton-Abbey|
anime|2534|Tsukihime|
cartoon|273|Tiny-Toon-Adventures|
movie|7114|Despicable-Me|
tv|4357|Dollhouse|
anime|13920|Goblin-Slayer|
tv|239|Knight-Rider|
cartoon|3472|Spectacular-Spider-Man|Spectacular Spider-Man
movie|2651|Cars|
cartoon|359|DarkWing-Duck|
comic|3840|Fantastic-Four|
movie|1381|Monsters-Inc|Monsters Inc.
anime|681|Robotech-Macross|Robotech/Macross
anime|3212|07-Ghost|07-Ghost
cartoon|1062|Courage-The-Cowardly-Dog|Courage: The Cowardly Dog
anime||No-6|No. 6
movie|13533|Wonder-Woman|Wonder Woman (Movie)
anime|1788|Azumanga-Daioh|
movie|126|Men-In-Black|
cartoon|11881|Over-the-Garden-Wall|
tv|104|Farscape|
game|6513|Final-Fantasy-XIV|
cartoon|8364|Wild-Kratts|
movie|2149|Balto|
tv|4966|Breaking-Bad|
tv|2916|Burn-Notice|
book|3111|Dark-Hunter-series|Dark-Hunter series
movie|110|Matrix|
tv|4285|Being-Human|
cartoon|2609|Hanna-Barbera|Hanna-Barbera
movie|6564|Mask-1994|Mask, 1994
play|765|Shakespeare|
movie|1162|IT|IT (Movie)
book|2093|Charlie-and-the-Chocolate-Factory|
movie|1264|Child-s-Play|Child's Play
cartoon|14336|DC-Super-Hero-Girls|
anime|4865|Nura-Rise-of-the-Yokai-Clan|Nura: Rise of the Yokai Clan
comic|339|Captain-America|Captain America (Comic)
game|2412|Final-Fantasy-XII|
anime|7568|Panty-Stocking-with-Garterbelt|Panty & Stocking with Garterbelt
game|6827|Red-Dead-Redemption|
movie|8223|Rio|
movie|1777|Van-Helsing|
tv|15631|Wednesday|
tv|1404|24|
movie|7465|Alpha-and-Omega|
anime||Finder-Series|
anime|11243|Food-Wars-Shokugeki-no-Souma|Food Wars! Shokugeki no Souma
tv|14442|Good-Omens|Good Omens (TV)
anime||Hakuouki|
movie|12047|John-Wick|
anime||Mr-Osomatsu|Mr. Osomatsu
anime||Snow-White-with-the-Red-Hair|
cartoon|13240|Trollhunters|
movie|2094|Fantastic-4|
book|5420|Witcher-Wied%C5%BAmin-Andrzej-Sapkowski|Witcher/Wiedzmin, Andrzej Sapkowski
game|9315|Corpse-Party|
book|3010|Host|
movie|3713|Tinkerbell|
comic|1059|Young-Justice|Young Justice (Comic)
tv|11941|Librarians-2014|Librarians, 2014
tv|13792|9-1-1|9-1-1
game|14211|Deltarune|
game|525|Final-Fantasy-IX|
cartoon|109|Futurama|
movie|1382|Ice-Age|
comic|220|Nightwing|
cartoon|145|Beavis-and-Butt-Head|Beavis and Butt-Head
movie|3334|Hercules|
tv|288|West-Wing|
game|9936|Ib|
cartoon|10781|Sonic-Underground|
anime|2459|Black-Cat|
movie|16092|K-Pop-Demon-Hunters|K-Pop Demon Hunters
tv|460|M-A-S-H|M*A*S*H
tv|14652|Mandalorian|
anime|6685|Queen-s-Blade|Queen's Blade
tv|14673|Witcher-2019|Witcher, 2019
game|14024|Detroit-Become-Human|Detroit: Become Human
game|1521|Dynasty-Warriors|
tv|3115|Flashpoint|
anime|3079|Hell-Girl|
movie|2081|Lost-Boys|
play|2361|RENT|
movie|3320|Anastasia|Anastasia (Movie)
cartoon|4466|Caillou|
anime||Captain-Tsubasa|
anime||Chrono-Crusade|
anime|7462|Freezing|
anime||Hamtaro|
anime|10582|Little-Witch-Academia|
game|325|Mechwarrior-Battletech|Mechwarrior/Battletech
cartoon|1708|My-Life-as-a-Teenage-Robot|
anime|11154|Noragami|
movie|5922|Princess-and-the-Frog|
anime||Samurai-Champloo|
anime||Samurai-Deeper-Kyo|
game|917|Baldur-s-Gate|Baldur's Gate
movie|166|Blade|
cartoon|794|Static-Shock|
movie|4208|All-Dogs-go-to-Heaven|
tv|37|JAG|
cartoon|84|King-of-the-Hill|
game|2640|Legend-of-Heroes|
tv|10714|Sam-Cat|Sam & Cat
cartoon|943|Godzilla-The-Series|Godzilla: The Series
game|583|Armored-Core|
game|3437|Saints-Row|
cartoon|1719|Arthur|
anime|1313|Darkstalkers|
movie|2211|Sky-High|
movie|4231|Snow-White-and-the-Seven-Dwarfs|
game|2718|Tales-of-the-Abyss|
game|3175|Tales-of-Vesperia|
book|413|Wheel-of-Time|
tv|2422|Ghost-Whisperer|
anime|6094|Idiots-Tests-and-Summoned-Beasts|Idiots, Tests, and Summoned Beasts
game|13800|Hollow-Knight|
movie|2428|King-Kong|
cartoon|15728|Murder-Drones|
movie|14266|Spider-Man-Into-the-Spider-Verse|Spider-Man: Into the Spider-Verse
movie|3009|WALL-E|WALL-E
game|12685|Yo-Kai-Watch|Yo-Kai Watch
cartoon|5618|Tom-and-Jerry|
anime|13636|Classroom-of-the-Elite|
anime|7207|Cross-Over|
play|3645|Dr-Horrible-s-Sing-Along-Blog|Dr. Horrible's Sing-Along Blog
game|458|Harvest-Moon|
anime|12109|Sonic-X|
cartoon|6879|X-Men|X-Men (Cartoon)
anime||Hana-Yori-Dango|
anime|2092|Howl-s-Moving-Castle|Howl's Moving Castle
movie|180|Mission-Impossible|Mission: Impossible
anime|5037|Sengoku-Basara|
tv|7742|Shake-It-Up|Shake It Up!
tv|14217|Station-19|
book|10964|Throne-of-Glass-series|
anime||Tiger-Bunny|Tiger & Bunny
anime|2259|Trinity-Blood|
book|7815|Dracula|Dracula (Book)
tv|12683|Jessica-Jones|
anime|3856|Natsume-s-Book-of-Friends|Natsume's Book of Friends
tv|386|One-Life-To-Live|
cartoon|8365|Wakfu|
game|13735|Cuphead|
game|15623|Goddess-of-Victory-Nikke|Goddess of Victory: Nikke
movie|2521|Hellraiser|
movie|5129|Jungle-Book|
anime|6025|Medaka-Box|
movie|6899|Lilo-Stitch|Lilo & Stitch (Movie)
cartoon|569|Smurfs|
game|13784|Xenoblade-Chronicles-2|
game|7509|Amnesia-The-Dark-Descent|Amnesia: The Dark Descent
tv|6611|Good-Luck-Charlie|
movie|13212|Moana|
movie|63|Evil-Dead-Army-of-Darkness|Evil Dead/Army of Darkness
game|1994|Fable|
anime|2699|Mermaid-Melody-Pichi-Pichi-Pitch|
movie|4219|Repo-The-Genetic-Opera|Repo! The Genetic Opera
cartoon|346|ThunderCats|
anime|4556|Future-Diary|
tv|11769|Gotham|
tv|1024|Queer-as-Folk|
cartoon|3304|Secret-Saturdays|
game|4581|Joker-Clover-Heart-no-Kuni-no-Alice|Joker/Clover/Heart no Kuni no Alice
anime|1118|Lupin-III|
tv|8508|Suits|
game|13104|Tales-of-Berseria|
book|12302|A-Court-of-Thorns-and-Roses|
cartoon|2198|American-Dad|
tv|7498|Blue-Bloods|
game|8989|Xenoblade-Chronicles|
movie|2797|Meet-the-Robinsons|
tv|2727|Robin-Hood-BBC|
game|6667|Roblox|
tv|13531|Barney-Friends|Barney & Friends
comic|56|DC-Elseworlds|
game|8136|Final-Fantasy-XIII-2|Final Fantasy XIII-2
anime||Flame-of-Recca|
tv|381|Frasier|
book|1199|Hardy-Boys-Nancy-Drew|Hardy Boys/Nancy Drew
tv|8518|My-Babysitter-s-a-Vampire|My Babysitter's a Vampire
tv|27|Pretender|
game|8733|Terraria|
book|2582|Vampires|
anime||Witch-Hunter-Robin|
anime||Angel-Sanctuary|
movie|3605|101-102-Dalmatians|101/102 Dalmatians
cartoon|15328|Arcane|
movie|12889|Batman-v-Superman-Dawn-of-Justice|Batman v Superman: Dawn of Justice
cartoon|5639|Dora-the-Explorer|
game|8969|Elsword|
tv|14125|Legacies|
tv|2966|Skins|
tv|2937|Tudors|
anime||009-1|009-1
tv|91|Law-and-Order|
movie|365|Scream|
game|9621|Star-Trek-Online|
movie|5684|Tarzan|
comic|2486|Young-Avengers|
anime|13488|Yu-Gi-Oh-VRAINS|Yu-Gi-Oh! VRAINS
cartoon|14549|Bluey|
anime|2958|Clannad|
game|1706|Fatal-Frame|
cartoon|13300|Mickey-Mouse-Friends|Mickey Mouse & Friends
tv|1571|Scrubs|
movie|13235|Sing-2016|Sing, 2016
anime|625|Urusei-Yatsura|
tv|178|A-Team|A-Team
anime|14003|Arifureta-From-Commonplace-to-World-s-Strongest|Arifureta: From Commonplace to World's Strongest
game|13754|Fortnite|
cartoon|12725|Sonic-Boom|
cartoon|2246|6teen|
cartoon|11871|BoBoiBoy|
cartoon|702|Buzz-Lightyear-of-Star-Command|
movie|1642|Great-Mouse-Detective|
anime|10372|Irregular-at-Magic-High-School|
anime|15145|Record-of-Ragnarok|
tv|1265|Casualty|
anime|13412|Miss-Kobayashi-s-Dragon-Maid|Miss Kobayashi's Dragon Maid
book|3534|Night-World-series|
anime|1132|Pet-Shop-of-Horrors|
comic|77|Spawn|
cartoon|2736|Storm-Hawks|
cartoon|290|SWAT-Kats|
comic|3790|Daredevil|Daredevil (Comic)
book|8179|Dr-Seuss-series|Dr. Seuss series
misc|547|Final-Fantasy-X-overs|Final Fantasy X-overs
movie|6236|Ghost-Rider|Ghost Rider (Movie)
movie|2090|Madagascar|
comic|4241|Umbrella-Academy|
movie|5748|Who-Framed-Roger-Rabbit|
anime||Outlaw-Star|
movie|2261|Corpse-Bride|
tv|11756|Forever|
game|13802|Girls-Frontline|Girls' Frontline
tv|2922|Moonlight|
game|5485|Ninja-Gaiden|
tv|10593|Orphan-Black|
game|8848|Shantae|
tv|486|Twilight-Zone|
book|503|Valdemar-universe|
game|4550|Wizard101|
anime|2039|Zatch-Bell|
tv|11884|Constantine|Constantine (TV)
game|5443|Crysis|
anime|2895|Darker-than-Black|
movie|3978|Doom|Doom (Movie)
movie|12031|Kingsman-The-Secret-Service|Kingsman: The Secret Service
tv|2423|Office|
comic|1918|Punisher|
tv|97|Sabrina-the-Teenage-Witch|
tv|8771|Secret-Circle|
anime|12852|Taimanin-Asagi|
book|2986|Devil-Wears-Prada|
game|3712|Nicktoons-Unite|Nicktoons Unite!
tv|1624|O-C|O.C.
game|4053|Fusion-Fall|
game|12284|Monster-Girl-Quest|
anime|13713|Mushoku-Tensei-Jobless-Reincarnation|Mushoku Tensei: Jobless Reincarnation
game|1982|Wario-Ware-Inc|Wario Ware Inc.
anime||Kamichama-Karin|
cartoon|13044|Elena-of-Avalor|
game|5795|Far-Cry|
book|688|Forgotten-Realms|
tv|335|Lois-and-Clark|
tv|1480|Monk|
game|13000|Stellaris|
anime||Psycho-Pass|Psycho-Pass
cartoon|3679|Chaotic|
anime|1737|Full-Metal-Panic|
tv|11984|Henry-Danger|
tv|3192|Holby-City|
tv|376|Man-From-UNCLE|
game|2456|Samurai-Warriors|
game|9809|Skullgirls|
anime||Count-Cain-God-Child|Count Cain: God Child
tv|5755|Community|
game|15493|Poppy-Playtime|
anime||Strawberry-Panic|Strawberry Panic!
book|2171|Cherub|
tv|15116|Loki|
book|7929|Lorien-Legacies|
anime|15281|Oshi-no-Ko|
movie|343|Rocky-Horror|
book|392|Song-of-the-Lioness|
tv|10425|Vikings|
anime||Maria-sama-ga-Miteru|Maria-sama ga Miteru
play|2405|Cats|
game|13356|For-Honor|
anime|11012|Gundam-Build-Fighters|
cartoon|4292|Huntik-Secrets-Seekers|Huntik: Secrets & Seekers
tv|1915|Sue-Thomas-F-B-Eye|Sue Thomas: F.B.Eye
book|3733|Winnie-the-Pooh|Winnie-the-Pooh
tv|1887|Drake-Josh|Drake & Josh
movie|740|Final-Destination|
movie|1150|Gamera|
comic|5963|Johnny-the-Homicidal-Maniac|
movie|2006|Mary-Poppins|Mary Poppins (Movie)
movie|7576|Megamind|
game|15475|Zenless-Zone-Zero|
book|2076|Frankenstein|
tv|1433|Law-and-Order-CI|Law and Order: CI
game|1456|Luigi-s-Mansion|Luigi's Mansion
tv|10087|Wolfblood|
anime||Cyborg-009|
game|2846|Battlefield|
book|10139|Guardians-of-Childhood-series|
cartoon|6946|Rocko-s-Modern-Life|Rocko's Modern Life
book|7881|A-Christmas-Carol|
tv|490|Andromeda|
cartoon|2796|Boondocks|
game|997|Conker-s-Bad-Fur-Day|Conker's Bad Fur Day
book|3738|Darkest-Powers|
game|2432|F-E-A-R|F.E.A.R.
cartoon|1848|Foster-s-Home-for-Imaginary-Friends|Foster's Home for Imaginary Friends
cartoon|73|Ghost-Busters-Real-Extreme|Ghost Busters (Real/Extreme)
movie|11508|Maleficent|
movie|430|Princess-Bride|
book|344|Redwall|
game|13067|Dead-by-Daylight|
book|432|Dune|
comic|1126|Jhonen-Vasquez|
tv|3668|Legend-of-the-Seeker|
movie|15756|Spider-Man-No-Way-Home|Spider-Man: No Way Home
game|6981|Vampire-The-Masquerade|Vampire: The Masquerade
tv|8515|A-N-T-Farm|A.N.T. Farm
movie|8320|Batman-Under-the-Red-Hood|Batman: Under the Red Hood
game|199|Chrono-Trigger|
tv|1824|Dead-Like-Me|
book|9473|Fault-in-Our-Stars|
game|1365|Golden-Sun|
cartoon|9317|Green-Lantern-The-Animated-Series|Green Lantern: The Animated Series
tv|2918|Pushing-Daisies|
game|5334|Yakuza|
anime||G-Gundam|G-Gundam
anime||Air-Gear|
game|9709|Asura-s-Wrath|Asura's Wrath
tv|397|Avengers-1961|Avengers, 1961
cartoon|2340|Gorillaz|
comic|5091|Hellblazer|
cartoon|10072|Littlest-Pet-Shop|
movie|4614|Monsters-vs-Aliens|Monsters vs. Aliens
book|3261|Morganville-Vampires|
cartoon|10944|Wander-over-Yonder|
tv|6157|Garo|
cartoon|482|Max-Steel|
tv|341|Red-Dwarf|
cartoon|10271|Slugterra|
game|12864|Stardew-Valley|
book|14033|Trials-of-Apollo-series|
tv|242|Battlestar-Galactica|
game|14799|Disney-Twisted-Wonderland|Disney: Twisted Wonderland
cartoon|1790|Martin-Mystery|
movie|233|Newsies|Newsies (Movie)
comic|1012|Ultimate-Marvel|
comic|3451|Adventures-of-Tintin|
movie|1857|Bourne-series|
book|3577|Carrie|Carrie (Book)
book|2378|Clique|
cartoon|15881|Kiff|
tv|2790|Life-on-Mars|
movie|2205|Mean-Girls|Mean Girls (Movie)
game|8815|Muv-Luv|Muv-Luv
game|4692|SEGA-Superstars|
tv|3882|Young-Dracula|
tv|9441|Batman-1966|Batman, 1966
book|2264|Dragonriders-of-Pern-series|
cartoon|2306|Johnny-Test|
tv|2476|Life-With-Derek|
cartoon|3098|Veggie-Tales|
anime||Rose-of-Versailles|
anime||Matantei-Loki-Ragnarok|
movie|5419|Hocus-Pocus|
cartoon|8738|Jake-and-the-Never-Land-Pirates|
game|6563|Metro-2033|
cartoon|2016|Super-Robot-Monkey-Team|
cartoon|2189|Flintstones|
tv|4380|Lie-to-Me|
cartoon|1037|Magic-School-Bus|
cartoon|9598|Mike-Lu-Og|Mike, Lu & Og
game|636|NiGHTS|
comic|6166|Scott-Pilgrim|
game|4543|Super-Robot-Wars|
cartoon|543|Where-on-Earth-is-Carmen-Sandiego|
anime||S-A|S.A
comic|6536|Kick-Ass|Kick-Ass
play|12569|Phantom-of-the-Opera|Phantom of the Opera (Play)
game|3644|Rainbow-Six-series|
comic|9033|Red-Hood-and-the-Outlaws|
movie|3773|Santa-Clause|
game|11550|Tomodachi-Life|
anime||Dragon-Knights|
anime||Yuruyuri|
movie|6764|Barbie|
game|9075|Tales-of-Xillia|
comic|7115|Teenage-Mutant-Ninja-Turtles|Teenage Mutant Ninja Turtles (Comic)
movie|3144|Eragon|
book|3556|It|It (Book)
cartoon|13363|Lion-Guard|
movie|2451|Ocean-s-11|Ocean's 11
cartoon|13620|OK-K-O-Let-s-Be-Heroes|OK K.O.! Let's Be Heroes
comic|6290|Supergirl|Supergirl (Comic)
game|3757|Valkyria-Chronicles|
game|10623|Watch-Dogs|
cartoon|3285|WordGirl|
movie|4382|Beetlejuice|Beetlejuice (Movie)
cartoon|311|Voltron|
cartoon|3314|Wolverine-the-X-Men|Wolverine & the X-Men
book|82|Goosebumps|
cartoon|9943|Madness-Combat|
cartoon|9927|Bob-s-Burgers|Bob's Burgers
cartoon|2740|El-Tigre|
movie|1666|Finding-Nemo|
cartoon|408|Inspector-Gadget|
book|1821|Janet-Evanovich|
cartoon|1748|Liberty-s-Kids|Liberty's Kids
movie|3103|Swan-Princess|
play|5096|Sweeney-Todd|Sweeney Todd (Play)
cartoon|4043|Batman-The-Brave-and-the-Bold|Batman: The Brave and the Bold
book|10314|Keeper-of-the-Lost-Cities|
movie|1295|Planet-of-the-Apes|
cartoon|14179|Dragon-Prince|
cartoon|2308|Loonatics-Unleashed|
movie|4974|Night-at-the-Museum|
cartoon|874|Recess|
movie|13205|Trolls|
cartoon|2195|Johnny-Bravo|
book|3229|Gone|
movie|8123|I-Am-Number-Four|
book|4229|Mercy-Thompson-series|
movie|5057|Space-Jam|
movie|3720|St-Trinian-s|St. Trinian's
book|3130|Temeraire|
comic|3891|Walking-Dead|Walking Dead (Comic)
cartoon|15843|Amazing-Digital-Circus|
cartoon|4262|Back-at-the-Barnyard|
book|3682|Chronicles-of-Vladimir-Tod|
movie|937|Dracula|Dracula (Movie)
misc|6866|Egyptian-Mythology|
movie|5072|Princess-Protection-Program|
cartoon|14901|Rapunzel-s-Tangled-Adventure|Rapunzel's Tangled Adventure
movie|1645|Ring-1998|Ring, 1998
book|3611|Sisters-Grimm|
cartoon|7545|T-U-F-F-Puppy|T.U.F.F. Puppy
cartoon|15111|Star-Wars-The-Bad-Batch|Star Wars: The Bad Batch
book|497|1984|
movie|12392|Ant-Man|Ant-Man
cartoon|1424|Aqua-Teen-Hunger-Force|
cartoon|727|Jem|
movie|4578|Lady-and-the-Tramp|
movie|1894|Mad-Max|
movie|4078|Bee-Movie|
movie|3854|Bolt|
cartoon|4468|Legion-of-Super-Heroes|Legion of Super Heroes (Cartoon)
book|8711|Miss-Peregrine-s-Home-for-Peculiar-Children|Miss Peregrine's Home for Peculiar Children
play|9489|Newsies|Newsies (Play)
movie|803|Crow|Crow (Movie)
book|6240|Heist-Society|
play|6484|Love-Never-Dies|
cartoon|11116|Mr-Peabody-Sherman|Mr. Peabody & Sherman
movie|2454|Pocahontas|
movie|9089|Puss-in-Boots-2011|Puss in Boots, 2011
movie|869|Silence-of-the-Lambs-Hannibal-Red-Dragon-Hannibal-Rising|Silence of the Lambs/Hannibal/Red Dragon/Hannibal Rising
book|5507|100-Wolf|100% Wolf
cartoon|1467|Beetlejuice|Beetlejuice (Cartoon)
movie|4883|Jumanji|
cartoon|2863|Life-and-Times-of-Juniper-Lee|
play|9961|Romeo-Juliet|Romeo & Juliet
movie|2466|Battle-Royale|
cartoon|1078|Care-Bears|
cartoon|312|Chip-n-Dale-Rescue-Rangers|Chip 'n' Dale Rescue Rangers
cartoon|14178|Hilda|
movie|1796|King-Arthur|
cartoon|11208|Uncle-Grandpa|
book|658|Young-Wizards|
movie|5682|Zombieland|
book|9287|1632-series|
comic|6432|Captain-Marvel-Shazam|Captain Marvel/Shazam
movie|7276|Expendables|
misc|638|Marching-Band|
movie|4579|Oliver-Company|Oliver & Company
cartoon|96|She-Ra-Princess-of-Power|She-Ra, Princess of Power
movie|4220|Sinbad-Legend-of-the-Seven-Seas|Sinbad: Legend of the Seven Seas
misc|12291|Welcome-to-Night-Vale|
cartoon|2111|Hi-Hi-Puffy-Ami-Yumi|
cartoon|13161|Milo-Murphy-s-Law|Milo Murphy's Law
movie|759|Robocop|
movie|13857|Zombies|
movie|15191|Black-Widow|
movie|1186|Moulin-Rouge|
book|4118|Secrets-of-the-Immortal-Nicholas-Flamel|
comic|10453|Grim-Tales|
cartoon|4790|Iron-Man-Armored-Adventures|Iron Man: Armored Adventures
misc|5847|Japanese-Mythology|
comic|6687|Losers|
movie|247|Monty-Python|
book|3906|Picture-of-Dorian-Gray|
cartoon|15266|What-If|What If...?
book|998|Dark-Tower-series|
comic|4959|Darkness|
movie|5726|How-the-Grinch-Stole-Christmas|
movie|13538|Kong-Skull-Island|Kong: Skull Island
play|4096|Little-Shop-of-Horrors|
movie|7146|Sorcerer-s-Apprentice-2010|Sorcerer's Apprentice, 2010
cartoon|9153|Spider-Man-The-Animated-Series|Spider-Man: The Animated Series
book|7663|13-to-Life|
cartoon|13253|PJ-Masks|
cartoon|196|Reboot|
movie|868|Road-to-Eldorado|
movie|10165|Winnie-the-Pooh|
cartoon|320|Biker-Mice-From-Mars|
book|4748|Borrowers-series|
movie|14305|Captain-Marvel|
book|6748|Diary-of-a-Wimpy-Kid|
movie|1383|Edward-Scissorhands|
movie|2339|Four-Brothers|
cartoon|10744|Grojband|
book|6024|Romeo-and-Juliet|
movie|11824|Book-of-Life|
cartoon|8128|Dan-Vs|Dan Vs.
movie|5288|Dinosaur|
movie|2969|Enchanted|
movie|3297|Jaws|
cartoon|4175|Next-Avengers-Heroes-of-Tomorrow|Next Avengers: Heroes of Tomorrow
comic|2468|V-for-Vendetta|
cartoon|15325|Big-City-Greens|
book|3049|Book-Thief|
movie|1999|Constantine|Constantine (Movie)
book|4484|Ender-s-Game-series|Ender's Game series
cartoon|13326|Infinity-Train|
book|3181|Kingdom-Keepers|
movie|8384|Lemonade-Mouth|
movie|1959|National-Treasure|
cartoon|6504|Archer|
book|556|Baby-Sitters-Club|
cartoon|14565|Casagrandes|
book|2086|Dr-Jekyll-and-Mr-Hyde|Dr. Jekyll and Mr. Hyde
book|3171|Fablehaven|
comic|5217|Girl-Genius|
book|3632|Great-Gatsby|
cartoon|3636|House-of-Mouse|
book|1882|Pendragon|
book|10287|Selection-Trilogy|
cartoon|1390|TaleSpin|
book|6000|Leviathan-series|
book|1110|Lord-of-the-Flies|
comic|2608|Marvel-Zombies|
cartoon|2050|Megas-XLR|
movie|6436|Remember-Me|
comic|10797|Star-Wars|Star Wars (Comic)
book|391|Watership-Down|
book|4183|Circle-Universe|
book|2507|Edgar-Allan-Poe|
comic|1963|Gold-Digger|
book|2101|Inkheart-Trilogy|
cartoon|243|Mighty-Ducks|
cartoon|11945|NFL-Rush-Zone|
cartoon|1170|Pinky-and-the-Brain|
book|3065|Vampire-Kisses|
cartoon|14570|Carmen-Sandiego-2019|Carmen Sandiego, 2019
misc|628|Dragon-Ball-Z-Sailor-Moon|Dragon Ball Z/Sailor Moon
book|6346|Mistborn-Trilogy|
cartoon|2766|Road-Rovers|
book|11242|Stormlight-Archive|
cartoon|3962|Backyardigans|
cartoon|1276|Captain-Planet|
cartoon|6653|Hero-108|Hero: 108
book|7705|Little-Red-Riding-Hood|
book|893|Mediator|
book|1109|Black-Jewels-Trilogy|
book|4648|H-I-V-E|H.I.V.E.
cartoon|6408|Hot-Wheels-Battle-Force-5|Hot Wheels: Battle Force 5
book|4180|Protector-of-the-Small-Quartet|
book|3504|War-of-the-Worlds|
book|4246|World-War-Z|
play|4670|13|
comic|3088|Excalibur|
misc|15302|Hololive|
book|2807|Bridge-to-Terabithia|
comic|10320|Deathstroke-the-Terminator|
book|3813|Pretty-Little-Liars-series|
comic|4071|Birds-Of-Prey|
book|6497|Caster-Chronicles|
book|1352|Charles-Dickens|
book|419|Dragonlance|
book|2621|Guardians-of-Ga-Hoole|Guardians of Ga'Hoole
book|5711|Hush-Hush|Hush, Hush
book|2771|Underland-Chronicles|
book|541|Anne-of-Green-Gables-series|
book|555|Tom-Clancy|
comic|10317|Aquaman|
book|1187|Deltora-Quest-series|
book|6086|Fallen-Lauren-Kate|Fallen, Lauren Kate
book|9442|Lunar-Chronicles|
book|280|Sleepy-Hollow|
book|4179|Immortals|
comic|4552|League-of-Extraordinary-Gentlemen|
book|804|Miles-Vorkosigan|
book|1632|Dalemark-Quartet|
book|2577|Jane-Eyre|
book|5015|Matilda|
book|3200|Oz-Series|
book|3080|Pirates-of-the-Caribbean-Jack-Sparrow|Pirates of the Caribbean: Jack Sparrow
comic|2485|Runaways|
comic|5289|X-Force|X-Force
book|11864|Carmilla|
play|4244|Into-the-Woods|
book|4701|Journey-to-the-West|
book|712|Neverwhere|
comic|1095|Superboy|
book|3107|Uglies|
book|2604|Women-of-the-Otherworld|
book|8205|310-series|
book|5641|Alpha-and-Omega-series|
book|1981|Bartimaeus-Trilogy|
play|13623|Be-More-Chill|
book|2592|Carpathian-Series|
play|13689|Heathers|
book|7609|Madeline-series|
book|5370|Mysterious-Benedict-Society-series|
book|1893|American-Gods|
book|9111|Bloodlines-series|
book|560|Dark-is-Rising-Sequence|
book|4884|Jeeves|
book|1675|Left-Behind|
comic|232|Legion-of-Super-Heroes|Legion of Super Heroes (Comic)
book|3965|Lovely-Bones|
comic|11570|Ms-Marvel|Ms. Marvel
book|3220|Demonata|
book|7274|Iron-Fey-Series|
book|1592|Old-Kingdom-Abhorsen-series|Old Kingdom/Abhorsen series
comic|2452|Robin|
book|3589|Shining|
book|11078|Captain-Underpants|
book|5092|Jurassic-Park|Jurassic Park (Book)
book|2663|Little-Women|
book|3888|Looking-for-Alaska|
book|6693|Millennium-Trilogy|
book|12690|Six-of-Crows|
book|1215|Sweet-Valley-series|
book|7792|Virals|
book|7604|13th-Reality-series|
book|6864|Bolo-series|
play|13348|Dear-Evan-Hansen|
book|3428|Honor-Harrington|
book|1974|Hunchback-of-Notre-Dame|Hunchback of Notre Dame (Book)
play|2407|Jesus-Christ-Superstar|
book|1707|Robert-Langdon-series|
book|2806|Wicked-series|
book|2835|Catcher-in-the-Rye|
book|2141|Charlie-Bone|
book|10040|Crossfire-series|
comic|2665|Fables|
book|1623|Holes|
play|6135|Macbeth|
book|12922|My-Teacher-Is-an-Alien-Series|
play|4826|Next-to-Normal|
book|4619|Perks-of-Being-a-Wallflower|
book|15367|Rivers-of-London-series|
comic|155|Wildstorm-Heroes|
book|6249|13-Little-Blue-Envelopes|
play|8709|A-Midsummer-s-Night-Dream|A Midsummer's Night Dream
book|3769|Power-of-Five-series|
book|8644|Warm-Bodies|
book|3920|Conan-series|
book|598|Giver|
book|2625|Saddle-Club|
book|1418|Time-Machine|
comic|14757|Erma|
comic|3087|Generation-X|
comic|7913|Power-Girl|
play|5127|West-Side-Story|
play|4889|Annie|
comic|8875|Blue-Beetle|
play|3199|Spring-Awakening|
comic|12746|Zoophobia|
comic|12640|Hawkeye|
play|8531|Starship|
comic|2437|Two-Kinds|
misc|742|Gundam-Wing-Sailor-Moon|Gundam Wing/Sailor Moon
comic|6287|Hanna-is-not-a-Boy-s-Name|Hanna is not a Boy's Name
play|2406|We-Will-Rock-You|
comic|60|Crow|Crow (Comic)
comic|5574|Green-Arrow|
comic|7495|Justice-Society-of-America|
comic|5108|Order-of-the-Stick|
play|6737|American-Idiot|
comic|10279|Journey-into-Mystery|
play|14647|Six|
play|8677|Book-of-Mormon|
play|11207|Nutcracker|
comic|274|Vertigo|
play|4252|1776|
comic|534|ElfQuest|
comic|10756|Les-L%C3%A9gendaires|Les Legendaires
comic|10460|Asterix|
comic|14517|Duck-Avenger|
play|5188|Jekyll-Hyde|Jekyll & Hyde
play|3349|Legally-Blonde|
play|4480|Seussical|
comic|2072|Sin-City|
comic|9519|Witchblade|
comic|947|Amalgam-Comics|
comic|5172|Mask|
play|5329|Oliver|Oliver!
comic|7786|Scandinavia-and-the-World|
play|4630|Scene|
comic|3326|30-Days-of-Night|
comic|8331|Avengers-Academy|
misc|9254|Canaanite-Mythology|
play|5114|Hair|
comic|10839|Zatanna|
play|4105|Avenue-Q|
comic|2296|Foxtrot|
comic|989|Gen13|
comic|6703|Housepets|Housepets!
play|4100|In-the-Heights|
comic|4374|Lackadaisy|
comic|5150|Looking-for-Group|
play|4763|Mary-Poppins|Mary Poppins (Play)
comic|7231|Phantom|
comic|10983|Red-Lantern|
play|5358|Tanz-der-Vampire|
comic|11421|A-Contract-With-God|
play|11591|A-Gentleman-s-Guide-to-Love-and-Murder|A Gentleman's Guide to Love and Murder
comic|3188|Amulet|
comic|3029|Dennis-the-Menace|
misc|10775|Estonian-Mythology|
play|5580|King-and-I|
play|9843|Much-Ado-About-Nothing|
comic|12083|Stand-Still-Stay-Silent|Stand Still. Stay Silent
comic|2772|300|
comic|13139|A-Matter-of-Life-and-Death|
play|8998|Addams-Family|Addams Family (Play)
comic|7571|Bone|
play|5105|Chess|
play|8688|Cyrano-de-Bergerac|
play|4840|Elisabeth|
play|9331|Ghost|
play|9822|Holy-Musical-B-man|Holy Musical B@man!
misc|14122|Hypnosis-Mic-%E3%83%92%E3%83%97%E3%83%8E%E3%82%B7%E3%82%B9%E3%83%9E%E3%82%A4%E3%82%AF|Hypnosis Mic/ヒプノシスマイク
comic|9279|Lenore-the-Cute-Little-Dead-Girl|
play|4637|Music-Man|
comic|8300|Slightly-Damned|
comic|6928|Wildstorm-Universe|
comic|11248|All-Star-Western|All-Star Western
misc|10774|Finnish-Mythology|
comic|4881|Global-Frequency|
play|14078|Mean-Girls|Mean Girls (Play)
comic|3674|Penny-Arcade|
comic|11156|Red-Sonja|
misc|10748|Sanrio|
comic|8170|99|
play|10610|A-Man-of-No-Importance|
comic|8049|Gotham-City-Sirens|
play|14346|Guy-Who-Didn-t-Like-Musicals|Guy Who Didn't Like Musicals
play|4551|Hairspray|
comic|15418|Lore-Olympus|
comic|5680|Marvel-1602|
comic|13112|Moon-Girl-and-Devil-Dinosaur|
comic|5985|New-Warriors|
play|7318|Oedipus-the-King|
play|11107|Sound-of-Music|
comic|4011|Uncle-Scrooge|
comic|6529|Usagi-Yojimbo|
play|4841|Zombie-Prom|
play|12264|42nd-Street|
comic|7886|8-Bit-Theater|8-Bit Theater
play|4585|A-Chorus-Line|
play|9753|A-Doll-s-House|A Doll's House
play|3860|Bare|
play|14736|Black-Friday|
comic|14477|Check-Please|Check, Please!
comic|1628|Dilbert|
comic|5235|Dreamer|
comic|7499|DreamKeepers|
comic|13521|Glass-Scientists|
play|7224|Grease|
comic|5955|Grimm-Fairy-Tales|
comic|9492|Gunnerkrigg-Court|
comic|10834|House-of-Secrets|
comic|15669|Judge-Dredd|
play|5493|Notre-Dame-de-Paris|
play|10606|Oklahoma|Oklahoma!
comic|9583|Romantically-Apocalyptic|
play|8027|Rom%C3%A9o-et-Juliette-de-la-Haine-%C3%A0-l-Amour|Romeo et Juliette: de la Haine a l'Amour
comic|7567|Secret-Warriors|
play|9323|Young-Frankenstein|
play|5576|25th-Annual-Putnam-County-Spelling-Bee|
play|4475|Aida|
comic|7724|American-Vampire|
play|13671|Anastasia|Anastasia (Play)
play|9494|Arsenic-and-Old-Lace|
play|8308|BLACK-WHITE|BLACK & WHITE
play|12236|Blood-Brothers|
play|6483|Cabaret|
play|12595|Cinderella|Cinderella (Play)
play|8690|Company|
play|6004|Fame|
play|5330|Fiddler-on-the-Roof|
comic|3291|Get-Fuzzy|
play|14421|Hadestown|
comic|7335|House-of-Mystery|
comic|4366|I-Luv-Halloween|
comic|4247|Misfile|
play|4544|Miss-Saigon|
play|5128|Monty-Python-s-Spamalot|Monty Python's Spamalot
comic|4497|Mouse-Guard|
comic|1964|Ninja-High-School|
comic|14146|Nova|
comic|3287|Pearls-Before-Swine|
play|2593|Producers|
comic|9414|Question|
comic|1397|Roman-Dirge|
comic|8210|Starfighter|
comic|10972|Sunstone|
comic|9745|Tank-Girl|
comic|10904|Tarot-Witch-of-the-Black-Rose|Tarot: Witch of the Black Rose
comic|456|Turok|
play|11254|Twelfth-Night|
comic|5834|VG-Cats|
play|10483|Wonderland|
misc|15247|17776-What-Football-Will-Look-Like-in-the-Future|17776/What Football Will Look Like in the Future
play|5267|9-to-5|
comic|13103|Afraid-of-Monsters|
comic|4844|Astounding-Wolf-Man|Astounding Wolf-Man
comic|7326|Atomic-Robo|
comic|7811|Authority|
comic|10470|Ava-s-Demon|Ava's Demon
comic|7999|Better-Days|
comic|6990|Bittersweet-Candy-Bowl|
comic|2415|Bizenghast|
play|8122|BLACK-PEARL|
play|10732|Bonnie-Clyde|Bonnie & Clyde
play|5694|Carmen|
play|8497|Children-of-Eden|
comic|3742|Dick-Tracy|
play|9888|Dracula-l-amour-plus-fort-que-la-mort|Dracula, l'amour plus fort que la mort
comic|2844|El-Goonish-Shive|
play|6702|Evita|
comic|2170|Extinctioners|
comic|4937|For-Better-or-For-Worse|
play|7982|Frogs|
comic|7319|Goon|
comic|11601|Gravston|
comic|9692|Hack-Slash|Hack/Slash
play|7223|How-to-Succeed-in-Business-Without-Really-Trying|
play|11430|If-Then|If/Then
play|8160|Importance-Of-Being-Earnest|
play|8425|Last-Five-Years|
comic|14241|Little-Nemo-in-Slumberland|
comic|10208|Love-is-in-the-Bag|
comic|14362|Lucky-Luke|
play|11375|Magic-Flute|
play|8506|Mozart-l-op%C3%A9ra-rock|Mozart, l'opera rock
play|6059|My-Fair-Lady|
comic|13045|Nimona|
comic|15531|Outsider|
comic|11296|Paranatural|
play|14390|Prom|
comic|11252|Property-of-Hate|
play|15504|Ride-The-Cyclone|
comic|2899|School-Days|
play|6971|South-Pacific|
comic|9459|Spinnerette|
comic|13967|Sraith-Picti%C3%BAr|Sraith Pictiur
play|7439|Starlight-Express|
play|6803|Three-Musketeers|
play|7817|Threepenny-Opera|
play|12370|Titanic|Titanic (Play)
comic|5272|Tom-Strong|
comic|16040|UnOrdinary|
play|6355|Urinetown|
play|4584|You-Can-t-Take-It-With-You|You Can't Take It With You
play|11204|1789-les-amants-de-la-Bastille|1789: les amants de la Bastille
play|8683|A-Wazak-Love-Story|
comic|6942|Albion|
comic|3159|Amazing-Screw-on-Head|Amazing Screw-on Head
comic|8220|Amory-Wars|
play|7713|Antigone|
play|4592|Anything-Goes|
comic|14880|Apocalyptic-Horseplay|
comic|9512|Archipelago|
play|15278|Atlantis|
play|7746|Blithe-Spirit|
play|9929|Bloody-Bloody-Andrew-Jackson|
comic|5212|Bloom-County|
play|8092|Boukensha-Tachi|
comic|10281|Boxer-Hockey|
play|9667|Brigadoon|
play|4999|Bye-Bye-Birdie|
comic|3158|Chickenhare|
play|5724|Cirque-du-Soleil|
play|4532|Closer|
comic|1351|CrossGen|
play|4669|Curtains|
comic|11809|Cyanide-and-Happiness|
play|12541|Doctor-Faustus|
play|5218|Dog-Sees-God-Confessions-of-a-Teenage-Blockhead|Dog Sees God: Confessions of a Teenage Blockhead
comic|2068|Dominic-Deegan|
play|9031|Dreamgirls|
comic|9028|Exiles|
play|5993|Fantasticks|
play|6555|Footloose|
play|10245|Frisky-Mannish|Frisky & Mannish
play|4854|Guys-and-Dolls|
play|8769|H-M-S-Pinafore|H.M.S. Pinafore
play|11478|Honk|Honk!
comic|14428|I-Don-t-Want-This-Kind-Of-Hero|I Don't Want This Kind Of Hero
play|6562|I-Kissed-a-Vampire|
comic|14338|I-Love-Yoo|
comic|14903|I-m-the-Grim-Reaper|I'm the Grim Reaper
play|15458|Iolanthe|
play|4586|Jersey-Boys|
play|11507|Joseph-and-the-Amazing-Technicolor-Dreamcoat|
play|12734|Light-in-the-Piazza|
comic|16214|Monica-Adventures|
play|6263|Mousetrap|
play|4572|Once-on-This-Island|
play|10809|Once-Upon-a-Mattress|
play|5671|Our-Town|
play|5514|Passion|
play|7334|Pirates-of-Penzance|
play|8609|Psycho-Beach-Party|
comic|15386|Room-of-Swords|
play|8543|See-How-They-Run|
play|10986|Sherlock-Holmes-The-Final-Adventure|Sherlock Holmes: The Final Adventure
comic|13349|Silver-Eye|
play|13688|Spies-Are-Forever|
play|10433|Starmites|
play|9905|State-Fair|
comic|8209|Teahouse|
play|4561|Thoroughly-Modern-Millie|
play|9802|Under-Milk-Wood|
comic|13622|Valerian-and-Laureline|
comic|7460|Vampirates|Vampirates!
play|13931|Waitress|
comic|8483|Warrior-U|
play|13347|Whistle-Down-the-Wind|
]==]

local CATEGORIES = {
  anime = true, book = true, cartoon = true, comic = true, game = true,
  misc = true, movie = true, play = true, tv = true,
}

local function split_plain(s, separator)
  local out, start = {}, 1
  while true do
    local i, j = string.find(s, separator, start, true)
    if not i then break end
    out[#out + 1] = trim(string.sub(s, start, i - 1))
    start = j + 1
  end
  out[#out + 1] = trim(string.sub(s, start))
  return out
end

local fandom_cache = nil

local function new_fandom(cat, fid, slug, label)
  if label == nil or label == "" then label = (string.gsub(slug, "[%-_]", " ")) end
  local f = { cat = cat, id = fid, slug = slug, label = label }
  f.key = fid or (cat .. "/" .. slug)
  f.value = fid and ("#" .. fid) or f.key
  return f
end

local function fandom_db()
  if fandom_cache then return fandom_cache end
  local list, by_id, by_slug = {}, {}, {}
  for line in string.gmatch(FANDOM_DATA, "[^\n]+") do
    local parts = split_plain(line, "|")
    local cat, fid, slug, label = parts[1], parts[2], parts[3], parts[4]
    if #parts > 4 then label = table.concat(parts, "|", 4) end
    if fid == "" then fid = nil end
    if cat and cat ~= "" and slug and slug ~= "" then
      local f = new_fandom(cat, fid, slug, label)
      list[#list + 1] = f
      if fid then by_id[fid] = f end
      by_slug[cat .. "/" .. string.lower(slug)] = f
    end
  end
  fandom_cache = { list = list, by_id = by_id, by_slug = by_slug }
  return fandom_cache
end

local function fandom_options()
  local out = {}
  for i, f in ipairs(fandom_db().list) do
    out[i] = { value = f.value, label = f.label }
  end
  return out
end

-- Accepts a pasted fandom URL. Returns a list of fandoms and the type.
local function fandoms_from_url(text)
  local path = string.match(text, "fanfiction%.net(/[^%s%?#]*)")
  if not path then return nil end
  local db = fandom_db()
  local slug, a, b = string.match(path, "^/([^/]+)[%-_]Crossovers/(%d+)/(%d+)")
  if slug then
    if b == "0" then
      return { db.by_id[a] or new_fandom(nil, a, slug) }, "crossover"
    end
    if db.by_id[a] and db.by_id[b] then
      return { db.by_id[a], db.by_id[b] }, "crossover"
    end
    return nil
  end
  local s2, id2 = string.match(path, "^/crossovers/([^/]+)/(%d+)")
  if s2 then
    return { db.by_id[id2] or new_fandom(nil, id2, s2) }, "crossover"
  end
  local cat, s = string.match(path, "^/(%a+)/([^/]+)/?$")
  if cat and CATEGORIES[cat] then
    return { db.by_slug[cat .. "/" .. string.lower(s)] or new_fandom(cat, nil, s) }, "regular"
  end
  return nil
end

-- Chosen value or hand-typed text -> fandom.
local function resolve_fandom(value)
  local db = fandom_db()
  local fid = string.match(value, "^#(%d+)$")
  if fid then
    local f = db.by_id[fid]
    if f then return { f } end
    return nil
  end
  if string.find(value, "fanfiction.net", 1, true) then return fandoms_from_url(value) end
  local cat, slug = string.match(value, "^(%a+)/([^/]+)$")
  if cat and db.by_slug[cat .. "/" .. string.lower(slug)] then
    return { db.by_slug[cat .. "/" .. string.lower(slug)] }
  end
  local wanted = norm(value)
  if wanted == "" then return nil end
  local prefix, contains
  for _, f in ipairs(db.list) do
    local n = norm(f.label)
    if n == wanted then return { f } end
    if not prefix and string.sub(n, 1, #wanted) == wanted then prefix = f end
    if not contains and string.find(n, wanted, 1, true) then contains = f end
  end
  local f = prefix or contains
  if f then return { f } end
  return nil
end

-- Fandoms that are only in the simple list have no id: it is read from their page.
local function ensure_id(f)
  if f.id then return f.id end
  local url = SITE .. f.cat .. "/" .. f.slug .. "/"
  local body = fetch(url)
  if not body then return nil end
  local fid = string.match(body, "cid1=(%d+)")
  if not fid then
    fail("Could not get the identifier for " .. f.label .. " for the crossover.", url)
    return nil
  end
  f.id = fid
  return fid
end

local function suffix(f)
  return (string.gsub(f.key, "[^%w]", "_"))
end

-- ===================================================================
-- Characters and worlds of the chosen fandom (read from its own page)
-- ===================================================================

local function select_options(body, names)
  for _, nm in ipairs(names) do
    local out = {}
    for _, o in ipairs(html_select(body, "select[name=" .. nm .. "] option")) do
      local v = o:attr("value")
      local label = trim(o.text)
      if v ~= "" and v ~= "0" and label ~= "" then
        out[#out + 1] = { v, label }
      end
    end
    if #out > 0 then return out end
  end
  return {}
end

local function clear_dyn()
  set_preference("ffn_dyn", "")
  set_preference("ffn_dyn_data", "")
end

local function save_dyn(kind, a, b, body)
  local lines = { "A\t" .. suffix(a) .. "\t" .. a.label }
  local function dump(tag, names)
    for _, o in ipairs(select_options(body, names)) do
      lines[#lines + 1] = tag .. "\t" .. o[1] .. "\t" .. o[2]
    end
  end
  dump("a", { "characterid1", "c1" })
  dump("w", { "verseid1", "v1" })
  if b then
    lines[#lines + 1] = "B\t" .. suffix(b) .. "\t" .. b.label
    dump("b", { "characterid3", "c3" })
    dump("y", { "verseid2", "v2" })
  end
  set_preference("ffn_dyn", kind .. ":" .. suffix(a) .. (b and ("|" .. suffix(b)) or ""))
  set_preference("ffn_dyn_data", table.concat(lines, "\n"))
end

local function read_dyn()
  local key = get_preference("ffn_dyn")
  local data = get_preference("ffn_dyn_data")
  if not key or key == "" or not data or data == "" then return nil end
  local d = { key = key, a = {}, b = {}, w = {}, y = {} }
  for line in string.gmatch(data .. "\n", "([^\n]*)\n") do
    local tag, v, label = string.match(line, "^([ABabwy])\t([^\t]*)\t(.*)$")
    if tag == "A" or tag == "B" then
      d[tag] = { suffix = v, label = label }
    elseif tag then
      local list = d[tag]
      list[#list + 1] = { v, label }
    end
  end
  if not d.A then return nil end
  return d
end

local function chars_for(d, sfx)
  if not d then return nil end
  if d.A and d.A.suffix == sfx then return d.a end
  if d.B and d.B.suffix == sfx then return d.b end
  return nil
end

-- Converts the selection into character ids. Returns nil on error.
local function char_ids(values, list, max, fandom_label)
  local ids = {}
  for _, v in ipairs(values) do
    local cid = string.match(v, "^#(%d+)$")
    if not cid and list then
      local wanted = norm(v)
      for _, c in ipairs(list) do
        if norm(c[2]) == wanted then cid = c[1] break end
      end
      if not cid and wanted ~= "" then
        for _, c in ipairs(list) do
          if string.find(norm(c[2]), wanted, 1, true) then cid = c[1] break end
        end
      end
    end
    if not cid then
      fail("Could not find the character \"" .. v .. "\" from " .. fandom_label .. ". Tap one of the suggestions.")
      return nil
    end
    ids[#ids + 1] = cid
  end
  if #ids > max then
    fail("The website allows at most " .. max .. " character(s) in that filter for " .. fandom_label .. ".")
    return nil
  end
  return ids
end

local function dyn_filters(d, search_only)
  local out = {}
  local pair = d.B ~= nil
  local function char_options(chars)
    local list = {}
    for i, c in ipairs(chars) do list[i] = { value = "#" .. c[1], label = c[2] } end
    return list
  end
  local function side(info, chars, worlds)
    if #chars > 0 then
      out[#out + 1] = {
        key = "ch_" .. info.suffix, type = "tag_input",
        label = "Characters from " .. info.label .. " (max " .. (pair and "2" or "4") .. ")",
        options = char_options(chars),
      }
      if not search_only then
        out[#out + 1] = {
          key = "chx_" .. info.suffix, type = "tag_input",
          label = "Exclude characters from " .. info.label .. " (max " .. (pair and "1" or "2") .. ")",
          options = char_options(chars),
        }
      end
    end
    if not search_only and #worlds > 0 then
      out[#out + 1] = {
        key = "w_" .. info.suffix, type = "select", label = "World / version of " .. info.label,
        options = options(worlds, "0", "All"), defaultValue = "0",
      }
      out[#out + 1] = {
        key = "wx_" .. info.suffix, type = "select", label = "Exclude world from " .. info.label,
        options = options(worlds, "0", "None"), defaultValue = "0",
      }
    end
  end
  side(d.A, d.a, d.w)
  if pair then side(d.B, d.b, d.y) end
  return out
end

-- ===================================================================
-- Story lists
-- ===================================================================

-- Works for the desktop layout (div.z-list) and the mobile one (div.bs).
local function parse_list(body)
  local items, seen = {}, {}
  local function add(link, row, cover)
    if not link then return end
    local sid = string.match(link:attr("href"), "/s/(%d+)")
    local title = trim(link.text)
    if not sid or seen[sid] or title == "" then return end
    seen[sid] = true
    local user = html_select_first(row, "a[href^=\"/u/\"]")
    items[#items + 1] = {
      title = title,
      url = SITE .. "s/" .. sid .. "/1/",
      author = user and trim(user.text) or nil,
      cover = cover,
    }
  end
  local rows = html_select(body, "div.z-list")
  if #rows > 0 then
    for _, row in ipairs(rows) do
      local img = html_select_first(row, "img.cimage")
      add(html_select_first(row, "a.stitle"), row, img and cover_url(img:attr("data-original")) or nil)
    end
  else
    for _, row in ipairs(html_select(body, "div.bs")) do
      add(html_select_first(row, "a[href^=\"/s/\"]"), row, nil)
    end
  end
  return items
end

local function has_next(body)
  return string.find(body, ">Next &#187;<", 1, true) ~= nil
    or string.find(body, ">Next »<", 1, true) ~= nil
    or string.find(body, ">Next &raquo;<", 1, true) ~= nil
end

local function load_list(url)
  local body = fetch(url)
  -- No body: the app shows the network error or the Cloudflare check.
  if not body then return empty_page() end
  if check_site_error(body, url) then return empty_page() end
  return { items = parse_list(body), hasNext = has_next(body) }, body
end

-- ===================================================================
-- Search by Fandom
-- ===================================================================

local function selected_fandoms(filters)
  local chosen, seen = {}, {}
  local cross_hint = false
  for field = 1, 2 do
    for _, v in ipairs(flist(filters, "fandom" .. field)) do
      local found, kind = resolve_fandom(v)
      if not found then
        fail("Could not find the fandom \"" .. v .. "\". Type a few letters and tap a suggestion, or paste the fandom URL.")
        return nil
      end
      if kind == "crossover" or field == 2 then cross_hint = true end
      for _, f in ipairs(found) do
        if not seen[f.key] then
          seen[f.key] = true
          chosen[#chosen + 1] = f
        end
      end
    end
  end
  if #chosen > 2 then
    fail("The website only allows combining 2 fandoms in one search.")
    return nil
  end
  return chosen, cross_hint
end

-- Page path. For pairs the lower-id fandom comes first.
local function fandom_path(chosen, cross)
  if #chosen == 2 then
    local a, b = chosen[1], chosen[2]
    local ida, idb = ensure_id(a), ensure_id(b)
    if not ida or not idb then return nil end
    if tonumber(ida) > tonumber(idb) then a, b, ida, idb = b, a, idb, ida end
    return a.slug .. "-and-" .. b.slug .. "-Crossovers/" .. ida .. "/" .. idb .. "/", "p", a, b
  end
  local f = chosen[1]
  if cross then
    local fid = ensure_id(f)
    if not fid then return nil end
    return f.slug .. "-Crossovers/" .. fid .. "/0/", "x", f
  end
  if not f.cat then
    fail("To view the plain fanfiction of that fandom, paste its normal URL, for example /anime/Naruto/.")
    return nil
  end
  return f.cat .. "/" .. f.slug .. "/", "r", f
end

local function browse(index, filters)
  local chosen, cross_hint = selected_fandoms(filters)
  if not chosen then return empty_page() end
  if #chosen == 0 then
    -- Nothing to browse without a fandom; the filter panel asks for one.
    return empty_page()
  end
  local cross = cross_hint or fstr(filters, "type", "regular") == "crossover"
  local path, kind, a, b = fandom_path(chosen, cross)
  if not path then return empty_page() end

  local params = {}
  local function add(k, v)
    local n = tonumber(v)
    if n and n > 0 then params[#params + 1] = "&" .. k .. "=" .. v end
  end
  add("srt", allowed(fstr(filters, "sort", "1"), SORT_BROWSE, "1"))
  add("g1", fstr(filters, "genre_a", "0"))
  add("g2", fstr(filters, "genre_b", "0"))
  add("_g1", fstr(filters, "genre_x", "0"))
  add("lan", fstr(filters, "language", "0"))
  add("r", allowed(fstr(filters, "rating", "10"), RATING_BROWSE, "10"))
  add("len", fstr(filters, "length", "0"))
  add("t", fstr(filters, "time", "0"))
  add("s", fstr(filters, "status", "0"))

  local d = read_dyn()
  local sa = suffix(a)
  if kind == "p" then
    local sb = suffix(b)
    local inc_a = char_ids(flist(filters, "ch_" .. sa), chars_for(d, sa), 2, a.label)
    if not inc_a then return empty_page() end
    local inc_b = char_ids(flist(filters, "ch_" .. sb), chars_for(d, sb), 2, b.label)
    if not inc_b then return empty_page() end
    local exc_a = char_ids(flist(filters, "chx_" .. sa), chars_for(d, sa), 1, a.label)
    if not exc_a then return empty_page() end
    local exc_b = char_ids(flist(filters, "chx_" .. sb), chars_for(d, sb), 1, b.label)
    if not exc_b then return empty_page() end
    add("c1", inc_a[1])
    add("c2", inc_a[2])
    add("c3", inc_b[1])
    add("c4", inc_b[2])
    add("_c1", exc_a[1])
    add("_c2", exc_b[1])
    add("v1", fstr(filters, "w_" .. sa, "0"))
    add("_v1", fstr(filters, "wx_" .. sa, "0"))
    add("v2", fstr(filters, "w_" .. sb, "0"))
    add("_v2", fstr(filters, "wx_" .. sb, "0"))
  else
    local inc = char_ids(flist(filters, "ch_" .. sa), chars_for(d, sa), 4, a.label)
    if not inc then return empty_page() end
    local exc = char_ids(flist(filters, "chx_" .. sa), chars_for(d, sa), 2, a.label)
    if not exc then return empty_page() end
    add("c1", inc[1])
    add("c2", inc[2])
    add("c3", inc[3])
    add("c4", inc[4])
    add("_c1", exc[1])
    add("_c2", exc[2])
    add("v1", fstr(filters, "w_" .. sa, "0"))
    add("_v1", fstr(filters, "wx_" .. sa, "0"))
  end
  if index > 0 then add("p", tostring(index + 1)) end

  local page, body = load_list(SITE .. path .. "?" .. table.concat(params))
  -- When the first page loads, characters and worlds are saved for the filters.
  if body and index == 0 then save_dyn(kind, a, b, body) end
  return page
end

-- ===================================================================
-- Website search (/search/)
-- ===================================================================

local function search_url(p)
  local c = p.chars or {}
  return SITE .. "search/?ready=1&keywords=" .. url_encode(p.keywords)
    .. "&categoryid=" .. (p.categoryid or "0")
    .. "&genreid1=" .. (p.g1 or "0")
    .. "&genreid2=" .. (p.g2 or "0")
    .. "&languageid=" .. (p.lan or "0")
    .. "&censorid=" .. (p.censor or "0")
    .. "&statusid=" .. (p.status or "0")
    .. "&type=story"
    .. "&match=" .. (p.match or "any")
    .. "&sort=" .. (p.sort or "")
    .. "&ppage=" .. tostring(p.page or 1)
    .. "&characterid1=" .. (c[1] or "0")
    .. "&characterid2=" .. (c[2] or "0")
    .. "&characterid3=" .. (c[3] or "0")
    .. "&characterid4=" .. (c[4] or "0")
    .. "&words=" .. (p.words or "0")
    .. "&formatid=" .. (p.formatid or "0")
end

-- Text typed while in Search by Fandom: searches inside the chosen fandom.
local function fandom_search(index, query, filters)
  local chosen, cross_hint = selected_fandoms(filters)
  if not chosen then return empty_page() end
  if #chosen > 1 then
    fail("The website text search only accepts one fandom. Clear the text to see the crossover of both.")
    return empty_page()
  end
  local f = chosen[1]
  local cross = cross_hint or fstr(filters, "type", "regular") == "crossover"
  local rating = allowed(fstr(filters, "rating", "10"), RATING_BROWSE, "10")
  if rating == "10" then rating = "0" elseif rating == "102" then rating = "103" end
  local p = {
    keywords = query,
    page = index + 1,
    g1 = fstr(filters, "genre_a", "0"),
    g2 = fstr(filters, "genre_b", "0"),
    lan = fstr(filters, "language", "0"),
    status = fstr(filters, "status", "0"),
    censor = rating,
    sort = fstr(filters, "sort", "1") == "2" and "datesubmit" or "",
    formatid = cross and "1" or "0",
  }
  if f then
    local fid = ensure_id(f)
    if not fid then return empty_page() end
    p.categoryid = fid
    p.formatid = cross and "1" or "2"
    local sfx = suffix(f)
    p.chars = char_ids(flist(filters, "ch_" .. sfx), chars_for(read_dyn(), sfx), 4, f.label)
    if not p.chars then return empty_page() end
  end
  if index == 0 then
    local d = read_dyn()
    if d and (not f or d.B or d.A.suffix ~= suffix(f)) then clear_dyn() end
  end
  return (load_list(search_url(p)))
end

local function words_search(index, query, filters)
  local keywords = query or fstr(filters, "keywords", nil)
  if not keywords then
    fail("Search Advanced needs keywords: type them in the search box or in the \"Keywords\" filter.")
    return empty_page()
  end
  local values = flist(filters, "category_fandom")
  if #values > 1 then
    fail("In Category choose only one fandom.")
    return empty_page()
  end
  local f = nil
  if values[1] then
    local found = resolve_fandom(values[1])
    if not found or #found ~= 1 then
      fail("Could not find the fandom \"" .. values[1] .. "\". Type a few letters and tap a suggestion.")
      return empty_page()
    end
    f = found[1]
  end
  local sort = allowed(fstr(filters, "search_sort", "0"), SORT_SEARCH, "0")
  local p = {
    keywords = keywords,
    page = index + 1,
    g1 = fstr(filters, "genre_a", "0"),
    g2 = fstr(filters, "genre_b", "0"),
    lan = fstr(filters, "language", "0"),
    status = fstr(filters, "status", "0"),
    censor = allowed(fstr(filters, "censor", "0"), CENSOR, "0"),
    match = allowed(fstr(filters, "match", "any"), MATCH, "any"),
    sort = sort ~= "0" and sort or "",
    words = allowed(fstr(filters, "words", "0"), WORDS, "0"),
    formatid = allowed(fstr(filters, "format", "0"), FORMAT, "0"),
    categoryid = allowed(fstr(filters, "section", "0"), SECTIONS, "0"),
  }
  if f then
    local fid = ensure_id(f)
    if not fid then return empty_page() end
    p.categoryid = fid
    local sfx = suffix(f)
    p.chars = char_ids(flist(filters, "ch_" .. sfx), chars_for(read_dyn(), sfx), 4, f.label)
    if not p.chars then return empty_page() end
  end

  local page = load_list(search_url(p))

  if index == 0 then
    if not f then
      clear_dyn()
    else
      -- Characters of the chosen fandom: a single read of its page.
      local d = read_dyn()
      if not d or d.B or d.A.suffix ~= suffix(f) then
        clear_dyn()
        if f.cat then
          local body = fetch(SITE .. f.cat .. "/" .. f.slug .. "/")
          if body and not site_error(body) then save_dyn("s", f, nil, body) end
        end
      end
    end
  end
  return page
end

-- ===================================================================
-- Catalog functions
-- ===================================================================

local function get_mode()
  if get_preference("ffn_search_mode") == "words" then return "words" end
  return "fandom"
end

function getCatalogList(index)
  if index > 0 then return empty_page() end
  local page = load_list(MOBILE .. "j/")
  page.hasNext = false
  return page
end

function getCatalogSearch(index, query)
  query = trim(query)
  if query == "" then return empty_page() end
  return (load_list(search_url({ keywords = query, page = index + 1 })))
end

function getCatalogFiltered(index, filters)
  filters = filters or {}
  local query = fstr(filters, "_query", nil)
  if get_mode() == "words" then return words_search(index, query, filters) end
  if query then return fandom_search(index, query, filters) end
  return browse(index, filters)
end

function getSettingsSchema()
  return {
    {
      key = "ffn_search_mode", type = "select", label = "Advanced search (filters)",
      current = get_mode(),
      options = {
        { value = "fandom", label = "Search by Fandom (fanfiction and crossovers)" },
        { value = "words", label = "Search Advanced (keywords)" },
      },
    },
  }
end

local function choice(key, label, list, default, first_value, first_label)
  return {
    key = key, type = "select", label = label,
    options = options(list, first_value, first_label), defaultValue = default,
  }
end

local function insert_all(list, extra)
  for _, x in ipairs(extra) do list[#list + 1] = x end
end

local function dynamic(search_only)
  local ok, out = pcall(function()
    local d = read_dyn()
    if not d or (search_only and d.B) then return {} end
    return dyn_filters(d, search_only)
  end)
  if ok then return out end
  return {}
end

function getFilterList()
  if get_mode() == "words" then
    local list = {
      { key = "keywords", type = "text", defaultValue = "",
        label = "Keywords (required; the search box also works)" },
      choice("match", "Search in", MATCH, "any"),
      { key = "category_fandom", type = "tag_input", options = fandom_options(),
        label = "Category: fandom (optional; type harr → Harry Potter)" },
    }
    insert_all(list, dynamic(true))
    insert_all(list, {
      choice("section", "Category: section (if no fandom chosen)", SECTIONS, "0"),
      choice("format", "Story type", FORMAT, "0"),
      choice("search_sort", "Sort by", SORT_SEARCH, "0"),
      choice("genre_a", "Genre A", GENRES, "0", "0", "All"),
      choice("genre_b", "Genre B", GENRES, "0", "0", "All"),
      choice("censor", "Rating", CENSOR, "0"),
      choice("language", "Language", LANGUAGES, "0", "0", "All"),
      choice("words", "Words", WORDS, "0"),
      choice("status", "Status", STATUS, "0"),
    })
    return list
  end

  local list = {
    choice("type", "Type", {
      { "regular", "Fanfiction (single fandom)" }, { "crossover", "Crossovers" },
    }, "regular"),
    { key = "fandom1", type = "tag_input", options = fandom_options(),
      label = "Fandom (type naru → Naruto)" },
    { key = "fandom2", type = "tag_input", options = fandom_options(),
      label = "Fandom 2 (⚠ in crossover, empty = All Crossovers)" },
  }
  insert_all(list, dynamic(false))
  insert_all(list, {
    choice("sort", "Sort by", SORT_BROWSE, "1"),
    choice("time", "Time range", TIME_RANGE, "0"),
    choice("genre_a", "Genre A", GENRES, "0", "0", "All"),
    choice("genre_b", "Genre B", GENRES, "0", "0", "All"),
    choice("genre_x", "Exclude genre", GENRES, "0", "0", "None"),
    choice("rating", "Rating", RATING_BROWSE, "10"),
    choice("language", "Language", LANGUAGES, "0", "0", "All"),
    choice("length", "Words", LENGTH, "0"),
    choice("status", "Status", STATUS, "0"),
  })
  return list
end

-- ===================================================================
-- Story page
-- ===================================================================

local function story_id(url)
  return string.match(url or "", "/s/(%d+)")
end

local function chapter_url(sid, n)
  return SITE .. "s/" .. sid .. "/" .. n .. "/"
end

local function load_story(url)
  local sid = story_id(url)
  if not sid then
    fail("The story URL is not valid: " .. tostring(url))
    return nil
  end
  local page_url = chapter_url(sid, 1)
  local body, r = fetch(page_url)
  if not body then
    fail("Could not open the story (HTTP " .. tostring(r and r.code)
      .. "). If a Cloudflare check appears, solve it in the app browser.", page_url)
    return nil
  end
  if check_site_error(body, page_url) then return nil end
  return body, sid
end

local function strip_crossover(s)
  s = string.gsub(s, "%s+Crossover$", "")
  s = string.gsub(s, "%s+Xover$", "")
  return s
end

local function is_category_link(href)
  return string.match(href, "^/%a+/$") ~= nil or string.match(href, "^/crossovers/%a+/$") ~= nil
end

local function genres_from(token, separator)
  local out = {}
  token = string.gsub(token, "Hurt/Comfort", "Hurt-Comfort")
  local rest = token .. separator
  local start = 1
  while true do
    local i, j = string.find(rest, separator, start, true)
    if not i then break end
    local g = trim(string.sub(rest, start, i - 1))
    if g == "Hurt-Comfort" then g = "Hurt/Comfort" end
    if not GENRE_NAMES[g] then return nil end
    out[#out + 1] = g
    start = j + 1
  end
  if #out == 0 then return nil end
  return out
end

-- meta: "Rated: X<sep>Language<sep>[Genres]<sep>[Characters]<sep>Chapters: ..."
local function parse_meta(info, meta, meta_html, separator, genre_separator)
  meta = trim((string.gsub(meta, "%s+", " ")))
  local tokens = split_plain(meta, separator)
  info.rating = trim((string.gsub(string.gsub(tokens[1] or "", "Rated:", ""), "Fiction", "")))
  info.language = tokens[2]
  local i = 3
  if tokens[i] then
    local g = genres_from(tokens[i], genre_separator)
    if g then
      info.genres = g
      i = i + 1
    end
  end
  local chars = {}
  while tokens[i] and not string.match(tokens[i], "^%a+:") and tokens[i] ~= "Complete" do
    if tokens[i] ~= "" then chars[#chars + 1] = tokens[i] end
    i = i + 1
  end
  if #chars > 0 then info.characters = table.concat(chars, ", ") end
  info.words = string.match(meta, "Words:%s*([%d,%.kKmM%+]*%d[kKmM%+]*)")
  info.chapters = string.match(meta, "Chapters:%s*(%d+)")
  info.reviews = string.match(meta, "Reviews:%s*([%d,%.kKmM%+]*%d[kKmM%+]*)")
  info.favs = string.match(meta, "Favs:%s*([%d,%.kKmM%+]*%d[kKmM%+]*)")
  info.follows = string.match(meta, "Follows:%s*([%d,%.kKmM%+]*%d[kKmM%+]*)")
  info.complete = string.find(meta, "Complete", 1, true) ~= nil
  info.updated = string.match(meta_html, "Updated:%s*<span data%-xutime=['\"]?(%d+)")
  info.published = string.match(meta_html, "Published:%s*<span data%-xutime=['\"]?(%d+)")
end

local function parse_story(body)
  local info = { genres = {}, fandoms = {} }
  local top = html_select_first(body, "#profile_top")
  if top then
    -- Desktop layout
    local t = html_select_first(top, "b.xcontrast_txt")
    info.title = t and trim(t.text) or nil
    local u = html_select_first(top, "a[href^=\"/u/\"]")
    info.author = u and trim(u.text) or nil
    local d = html_select_first(body, "#profile_top > div.xcontrast_txt")
    info.summary = d and trim(d.text) or nil
    local large = html_select_first(body, "#img_large img")
    info.cover = large and cover_url(large:attr("data-original")) or nil
    if not info.cover then
      local small = html_select_first(top, "img.cimage")
      info.cover = small and (cover_url(small:attr("data-original")) or cover_url(small:attr("src"))) or nil
    end
    local meta = html_select_first(top, "span.xgray")
    if meta then parse_meta(info, meta.text, meta.html, " - ", "/") end
    for _, a in ipairs(html_select(body, "#pre_story_links span.lc-left a")) do
      if not is_category_link(a:attr("href")) then
        info.fandoms[#info.fandoms + 1] = strip_crossover(trim(a.text))
      end
    end
  else
    -- Mobile layout (no summary or cover)
    local t = html_select_first(body, "#content div b")
    info.title = t and trim(t.text) or nil
    local u = html_select_first(body, "#content a[href^=\"/u/\"]")
    info.author = u and trim(u.text) or nil
    local head, meta = string.match(body, "<div id=['\"]?content['\"]?>(.-)(Rated:.-)<hr")
    if meta then
      parse_meta(info, text_of(meta), meta, ", ", " & ")
      info.chapters = info.chapters or string.match(body, "var chs%s*=%s*(%d+)")
      for href, label in string.gmatch(head, "<a%s+href=['\"]([^'\"]+)['\"]>(.-)</a>") do
        if not is_category_link(href) and not string.match(href, "^/u/") then
          info.fandoms[#info.fandoms + 1] = strip_crossover(text_of(label))
        end
      end
    end
  end
  return info
end

local last_body, last_info = nil, nil

local function story_info(url)
  local body = load_story(url)
  if not body then return nil end
  if body ~= last_body then
    last_info = parse_story(body)
    last_body = body
  end
  return last_info
end

function getBookTitle(url)
  local info = story_info(url)
  if not info then return "" end
  if not info.title or info.title == "" then
    fail("Story not found (it may have been deleted).", url)
    return ""
  end
  return info.title
end

function getBookCoverImageUrl(url)
  local info = story_info(url)
  return info and info.cover or nil
end

function getBookAuthor(url)
  local info = story_info(url)
  return info and info.author or nil
end

function getBookDescription(url)
  local info = story_info(url)
  if not info then return nil end
  local lines = {}
  local function row(...)
    local parts = {}
    for i = 1, select("#", ...), 2 do
      local label, value = select(i, ...)
      if value and value ~= "" then parts[#parts + 1] = label .. ": " .. value end
    end
    if #parts > 0 then lines[#lines + 1] = table.concat(parts, " · ") end
  end
  row("Fandom", table.concat(info.fandoms, ", "))
  row("Rated", info.rating, "Language", info.language)
  row("Words", info.words, "Chapters", info.chapters)
  row("Favorites", info.favs, "Follows", info.follows, "Reviews", info.reviews)
  row("Characters", info.characters)
  row("Published", date_from_epoch(info.published), "Updated", date_from_epoch(info.updated))
  local stats = table.concat(lines, "\n")
  if info.summary and info.summary ~= "" then
    return info.summary .. "\n\n" .. stats
  end
  return stats
end

function getBookGenres(url)
  local info = story_info(url)
  if not info then return {} end
  local labels = {}
  for _, g in ipairs(info.genres) do labels[#labels + 1] = g end
  for _, g in ipairs(info.fandoms) do labels[#labels + 1] = g end
  if info.rating and info.rating ~= "" then labels[#labels + 1] = "Rated " .. info.rating end
  return LIB("meta").collectGenres(labels)
end

function getBookStatus(url)
  local info = story_info(url)
  if not info then return nil end
  return LIB("meta").status(info.complete and "Completed" or "Ongoing")
end

function getBookLastUpdate(url)
  local info = story_info(url)
  if not info then return nil end
  return date_from_epoch(info.updated or info.published)
end

function getBookExtras(url)
  local ok, extras = pcall(function()
    local info = story_info(url)
    local code = info and info.language and ISO[string.lower(info.language)]
    if code then return { language = code } end
    return {}
  end)
  if ok then return extras end
  return {}
end

-- ===================================================================
-- Chapters
-- ===================================================================

function getChapterList(url)
  local body, sid = load_story(url)
  if not body then return {} end
  local chapters = {}
  -- Desktop: the dropdown carries the titles (the page repeats it twice).
  local box = html_select_first(body, "select#chap_select")
  if box then
    for _, o in ipairs(box:select("option")) do
      local n = tonumber(o:attr("value"))
      if n then
        local title = trim((string.gsub(o.text, "^%s*%d+%.%s*", "")))
        if title == "" then title = "Chapter " .. n end
        chapters[#chapters + 1] = { title = title, url = chapter_url(sid, n) }
      end
    end
  end
  if #chapters == 0 then
    -- Mobile: it only says how many chapters there are.
    local total = tonumber(string.match(body, "var chs%s*=%s*(%d+)"))
    if total then
      for n = 1, total do
        chapters[n] = { title = "Chapter " .. n, url = chapter_url(sid, n) }
      end
    end
  end
  if #chapters == 0 then
    local info = parse_story(body)
    if not html_select_first(body, "#storytext") and not html_select_first(body, "#storycontent") then
      fail("Could not find the chapters of this story.", chapter_url(sid, 1))
      return {}
    end
    chapters[1] = { title = (info.title and info.title ~= "") and info.title or "Chapter 1",
      url = chapter_url(sid, 1) }
  end
  return chapters
end

function getChapterListHash(url)
  local body = load_story(url)
  if not body then return nil end
  local info = parse_story(body)
  local count = info.chapters or string.match(body, "var chs%s*=%s*(%d+)") or "1"
  return count .. ":" .. (info.updated or info.published or "")
end

function getChapterText(html, url)
  local box = html_select_first(html, "#storytext") or html_select_first(html, "#storycontent")
  if not box then
    if not check_site_error(html, url) then
      fail("Could not find the chapter text. Open it in the app browser in case there is a check.", url)
    end
    return ""
  end
  local cleaned = html_remove(box, "script", "style", "ins", "iframe", "button")
  -- Keep scene breaks visible as plain text instead of returning HTML.
  cleaned = string.gsub(cleaned, "<[hH][rR][^>]*>", "<p>* * *</p>")
  local text = html_text(cleaned) or ""
  return LIB("content").standardTransforms(text, { domain = baseUrl, lang = "en" })
end
