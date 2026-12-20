-- Offline smoke test for C-Spam Core.
-- Run from the repo root with LuaJIT (same Lua 5.1 dialect WoW uses):
--   luajit tests/smoke.lua
-- Stubs the handful of WoW APIs the Core modules touch, loads the real
-- Normalizer/Engine/DefaultPacks, and asserts end-to-end filter behavior.
string.trim = function(s) return (s:match("^%s*(.-)%s*$")) end
table.wipe = table.wipe or function(t) for k in pairs(t) do t[k] = nil end return t end
time = os.time
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function() end }
end
UnitName = function() return "Tester" end
IsInGuild = function() return false end
IsInGroup = function() return false end
IsInRaid = function() return false end
GetNumGuildMembers = function() return 0 end
GetNumGroupMembers = function() return 0 end
GetGuildRosterInfo = function() return nil end

local CSPAM = {}
local function loadaddon(path)
    local chunk = assert(loadfile(path))
    chunk("C-Spam", CSPAM)
end
loadaddon("Data/DefaultPacks.lua")
loadaddon("Core/Normalizer.lua")
loadaddon("Core/Engine.lua")

CSPAM.db = {
    enabled = true,
    action = "HIDE",
    packs = { politics = true, sexuality = true, boosting = true, toxicity = true, nsfw = true, erp = true },
    customWords = {
        { text = "link", mode = "CONTAINS", enabled = true },
        { text = "gold", mode = "EXACT", enabled = true },
    },
    whitelist = { friends = true, guild = true, party = true, characters = { baddie = true } },
    channelGroups = {},
    options = { checkLeet = true, collapseRepeats = true, logFiltered = true, maxLogEntries = 100 },
    filteredLog = {},
    stats = { totalScanned = 0, totalFiltered = 0 },
}

local E = CSPAM.Engine
E:RebuildIndex()

local nextLine = 0
local function eval(msg, sender, lineID)
    if not lineID then
        nextLine = nextLine + 1
        lineID = nextLine
    end
    return E:EvaluateMessage(msg, sender or "Spammer", nil, "Trade", lineID)
end

local failures = 0
local function check(name, cond)
    print((cond and "PASS  " or "FAIL  ") .. name)
    if not cond then failures = failures + 1 end
end

check("phrase 'm+ carry' fires", eval("WTS M+ CARRY cheap runs!").shouldFilter == true)
check("leet 'trvmp' fires via trump", eval("vote trvmp 2028").shouldFilter == true)
check("spaced 't r u m p' fires", eval("t r u m p rally now").shouldFilter == true)
check("collapsed 'trumpppp' fires", eval("trumpppp lol").shouldFilter == true)
check("innocent message passes", eval("anyone up for a dungeon?").shouldFilter == false)

local linked = "|cff0070dd|Hitem:19019::::::::80:::::|h[Thunderfury]|h|r for sale 500"
check("item link does not trip CONTAINS 'link'", eval(linked).shouldFilter == false)

CSPAM.db.action = "MASK"
E:InvalidateCache()
local r = eval("WTS GOLD CHEAP")
check("MASK censors 'WTS GOLD CHEAP'", r.shouldFilter == true and r.maskedText == "WTS **** CHEAP")
local r2 = eval((linked:gsub("for sale", "gold sale")))
check("MASK keeps hyperlink intact",
    r2.shouldFilter == true
    and r2.maskedText:find("|Hitem:", 1, true) ~= nil
    and r2.maskedText:find("****", 1, true) ~= nil)
CSPAM.db.action = "HIDE"
E:InvalidateCache()

local before = CSPAM.db.stats.totalScanned
eval("unique message alpha bravo", "Spammer", 999)
eval("unique message alpha bravo", "Spammer", 999) -- same line id: second chat frame
check("same lineID counted once", CSPAM.db.stats.totalScanned == before + 1)

CSPAM.db.filteredLog = {}
local filteredBefore = CSPAM.db.stats.totalFiltered
eval("WTS M+ CARRY spamrun", "GoldBot", 1001)
eval("WTS M+ CARRY spamrun", "GoldBot", 1002)
eval("WTS M+ CARRY spamrun", "GoldBot", 1003)
check("repeat spam aggregates in log",
    #CSPAM.db.filteredLog == 1 and CSPAM.db.filteredLog[1].count == 3)
check("repeats still counted in stats", CSPAM.db.stats.totalFiltered == filteredBefore + 3)

-- Live-spam replay: modern raid-sale ads avoid classic boost/carry/gold words
local RAID_LINK = "|cff66bbff|Hjournal:0:1300:16|h[The Voidspire]|h|r"
check("raid-sale boilerplate fires (saved heroic / gold only)",
    eval("WTS BEST SERVICE. " .. RAID_LINK .. " SPOREFALL SAVED HEROIC [GOLD ONLY - PAY IN RAID] PM for booking.").shouldFilter == true)
check("'WTS M+0 Dungeons' fires via 'wts m+'",
    eval("[WTS M+0 Dungeons. Buy 6, Get 2 FREE! Starts within a few minutes!]").shouldFilter == true)
check("legit 'saved to heroic' passes",
    eval("i got saved to heroic tonight so cant come").shouldFilter == false)

-- Renamed-battle-pet trick: the whole ad lives in link DISPLAY text
local PET_AD = "|cff0070dd|Hbattlepet:162:25:3:1546:325:278:BattlePet-0-000B1DE348|h[WTS M+0 Dungeons. Buy 6, Get 2 FREE!]|h|r Book early. "
    .. "|cff0070dd|Hbattlepet:162:25:3:1546:325:278:BattlePet-0-000B1DE349|h[Visit gamer-choice.com]|h|r"
check("ad hidden in link display text fires", eval(PET_AD).shouldFilter == true)
local STORE_AD = "|cffffd000|Hquest:12345:70|h[GREAT VAULT]|h|r Your S2 Vault fills NOW, unlocks Aug 19 "
    .. "|cff66bbff|Hquest:12346:70|h[MythicStore.com]|h|r"
check("mythicstore link ad fires", eval(STORE_AD).shouldFilter == true)
check("epiccarry website fires", eval("visit epiccarry.net for info").shouldFilter == true)
check("8/8 heroic full clear fires", eval("WTS STARTING NOW Heroic Full clear 8/8 CHEAPEST Prices").shouldFilter == true)
check("casino roll spam fires", eval("casino is open! ROLL ANYTHING HIGHER THAN 49").shouldFilter == true)
check("israel discourse fires", eval("cucking for israel is cringe af").shouldFilter == true)
check("skill issue fires", eval("massive skill issue tbh").shouldFilter == true)
check("Cyrillic Te WTS bypass fires", eval("[W\208\162S] carry").shouldFilter == true)
check("'Selling HEROIC' ad fires", eval("Selling HEROIC VA 8/8 full clear").shouldFilter == true)
check("'Selling MYTHIC' fires", eval("Selling MYTHIC 8/8 fast").shouldFilter == true)
check("'Selling M+' fires", eval("Selling M+ keys vault cap").shouldFilter == true)
check("'coupon code' fires", eval("use coupon code 'guild' for 15% off").shouldFilter == true)
check("'off coupon' fires", eval("special 15% OFF coupon: 'guild'").shouldFilter == true)

check("safe character bypasses", eval("m+ carry cheap", "Baddie-Realm").shouldFilter == false)
check("IsValidMode rejects HTTPS / accepts phrase",
    E:IsValidMode("HTTPS") == false and E:IsValidMode("phrase") == true)
check("'newts moved' passes ('wts m+' anchored)",
    eval("newts moved into my garden").shouldFilter == false)

-- NSFW pack: the goon family is EXACT, so it matches whole tokens only
check("'gooning' fires", eval("anyone else gooning tonight").shouldFilter == true)
check("'gooner' fires", eval("what a gooner").shouldFilter == true)
check("'goon' alone fires", eval("straight up goon behavior").shouldFilter == true)
check("stretched 'goooooning' fires (repeat collapse)",
    eval("bro is goooooning").shouldFilter == true)
check("leet 'g00ning' fires", eval("he is g00ning again").shouldFilter == true)
-- Substring safety: EXACT is a token-set lookup, not a find()
check("'dragoon' passes (not a goon token)",
    eval("my dragoon transmog looks great").shouldFilter == false)
check("'lagoon' passes (not a goon token)",
    eval("meet me at the lagoon in vashjir").shouldFilter == false)

-- Masturbation stems are CONTAINS, so the whole family is two rules
check("'masturbating' fires via stem", eval("stop masturbating in trade").shouldFilter == true)
check("'masturbation' fires via stem", eval("no masturbation talk please").shouldFilter == true)
check("misspelled 'masterbate' fires", eval("he said masterbate lol").shouldFilter == true)

-- NSFW pack, wider signature set. CONTAINS stems catch whole families...
check("'motherfucker' fires via 'fuck' stem", eval("motherfucker that was close").shouldFilter == true)
check("'bullshit' fires via 'shit' stem", eval("this is bullshit honestly").shouldFilter == true)
check("'dickhead' fires", eval("he is a total dickhead").shouldFilter == true)
check("'onlyfans' fires", eval("check my onlyfans link").shouldFilter == true)
check("phrase 'deez nuts' fires", eval("hit em with the deez nuts joke").shouldFilter == true)
-- ...while short anatomical terms stay EXACT so they cannot match inside words
check("'class/assist/pass' pass ('ass' is EXACT)",
    eval("great class, nice assist, pass me the flag").shouldFilter == false)
check("'titan/title' pass ('tits' is EXACT)",
    eval("titan forged title on that item").shouldFilter == false)
check("'document/cucumber' pass ('cum' is EXACT)",
    eval("documented accumulation, cucumber salad").shouldFilter == false)
check("'coarse/sparse/parse' pass ('arse' is EXACT)",
    eval("coarse hoarse sparse parse").shouldFilter == false)
check("'analysis/analyze' pass ('anus' is EXACT)",
    eval("running analysis to analyze the logs").shouldFilter == false)
check("'scatter shot' passes ('scat' is EXACT)",
    eval("scatter shot then disengage").shouldFilter == false)
check("'cockatrice/peacock' pass ('cock' is EXACT)",
    eval("cockatrice eye and a peacock feather").shouldFilter == false)
check("'buttress' passes ('butt' is EXACT)",
    eval("buttress the wall on the left").shouldFilter == false)
check("'penis' fires (EXACT)", eval("penis jus gets in the way").shouldFilter == true)
check("'peninsula' passes ('penis' is EXACT)",
    eval("heading to the peninsula in swamp of sorrows").shouldFilter == false)

-- Political pack: reproductive rights, extremism, manosphere, drama
-- streamers and culture-war buzzwords
check("'abortion' fires", eval("abortion talk in trade again").shouldFilter == true)
check("'anti-abortion' fires via the 'abortion' token",
    eval("the anti-abortion guy is back").shouldFilter == true)
check("'prolife' fires", eval("he is prolife apparently").shouldFilter == true)
check("phrase 'planned parenthood' fires", eval("someone typed planned parenthood").shouldFilter == true)
check("'neo-nazi' fires via the 'nazi' token", eval("that is neo-nazi stuff").shouldFilter == true)
check("plural phrase 'white supremacists' fires", eval("white supremacists in general").shouldFilter == true)
check("phrase 'proud boys' fires", eval("proud boys flag guy").shouldFilter == true)
check("'zionist' fires", eval("calling everyone a zionist").shouldFilter == true)
check("'hamas' fires", eval("hamas this hamas that").shouldFilter == true)
check("leet '1nc3l' fires via incel", eval("what an 1nc3l").shouldFilter == true)
check("'looksmaxxing' fires via the 'looksmax' stem", eval("day 40 of looksmaxxing").shouldFilter == true)
check("phrase 'andrew tate' fires", eval("andrew tate clip in trade").shouldFilter == true)
check("phrase 'fresh and fit' fires", eval("fresh and fit podcast").shouldFilter == true)
check("'asmongold' fires", eval("asmongold reacted to it").shouldFilter == true)
check("phrase 'hasan piker' fires", eval("hasan piker stream tonight").shouldFilter == true)
check("'xqc' fires", eval("xqc yelling again").shouldFilter == true)
check("'kick.com' fires", eval("watch me on kick.com/somebody").shouldFilter == true)
check("phrase 'virtue signaling' fires", eval("pure virtue signaling").shouldFilter == true)
check("phrase 'cancel culture' fires", eval("cancel culture is wild").shouldFilter == true)
check("'snowflake' fires", eval("cry more snowflake").shouldFilter == true)
check("'psyop' fires", eval("it's a psyop").shouldFilter == true)
check("'cucked' fires", eval("got cucked by rng").shouldFilter == true)
check("'cuckoo' passes ('cuck' is EXACT)", eval("cuckoo clock on the wall").shouldFilter == false)
check("'grooming' passes ('groomer' is EXACT)",
    eval("grooming my pet at the stable").shouldFilter == false)
check("'kicked' passes ('kick.com' needs the domain)", eval("got kicked from the group").shouldFilter == false)
check("'abort' passes", eval("abort abort, wipe it").shouldFilter == false)
check("'mogging' passes (transmog slang, not a rule)",
    eval("mogging with my new transmog").shouldFilter == false)
check("'kkkkkk' laughter passes ('kkk' is EXACT)", eval("kkkkkk that was funny").shouldFilter == false)
check("'great replacement' gear talk passes",
    eval("a great replacement for my trinket").shouldFilter == false)
check("'simp' fires (EXACT)", eval("stop being a simp").shouldFilter == true)
check("'simping' fires (EXACT)", eval("the only thing worth simping for").shouldFilter == true)
check("'simple' passes ('simp' is EXACT)", eval("that is a simple quest").shouldFilter == false)
check("'politician' fires", eval("defend their favorite politicians online").shouldFilter == true)

-- Sexuality, Gender & Identity pack
check("'homosexual' fires", eval("talking about homosexual issues in trade").shouldFilter == true)
check("'homosexuals' fires", eval("some homosexuals were debating").shouldFilter == true)
check("'homosexuality' fires", eval("topic of homosexuality again").shouldFilter == true)
check("'heterosexual' fires", eval("he claims he is heterosexual").shouldFilter == true)
check("'bisexual' fires", eval("bisexual pride").shouldFilter == true)
check("'gay' fires", eval("that is so gay").shouldFilter == true)
check("'lesbian' fires", eval("lesbian dating guild").shouldFilter == true)
check("'lgbtq' fires", eval("lgbtq rights discussion").shouldFilter == true)
check("'trans' alone fires (EXACT)", eval("he said he is trans").shouldFilter == true)
check("leet 'tr@ns' fires via trans", eval("he is tr@ns").shouldFilter == true)
check("'transgender' fires", eval("transgender debate in trade").shouldFilter == true)
check("phrase 'trans rights' fires", eval("trans rights are human rights").shouldFilter == true)
check("phrase 'pride month' fires", eval("happy pride month everyone").shouldFilter == true)
check("phrase 'gender identity' fires", eval("discussing gender identity").shouldFilter == true)
check("'non-binary' fires via phrase", eval("identifies as non-binary").shouldFilter == true)
check("'femboy' fires", eval("what a cute femboy").shouldFilter == true)
check("'ladyboy' fires", eval("ladyboy stream tonight").shouldFilter == true)
check("'shemale' fires", eval("watching shemale stuff").shouldFilter == true)
check("'crossdresser' fires", eval("he is a crossdresser").shouldFilter == true)
check("'sissy' fires", eval("sissy behavior").shouldFilter == true)
check("'deadname' fires", eval("stop deadnaming people").shouldFilter == true)
check("'misgender' fires", eval("trying to misgender everyone").shouldFilter == true)
check("'pronouns' fires", eval("what are your pronouns").shouldFilter == true)
check("phrase 'fudge packer' fires (moved from nsfw)", eval("calling him a fudge packer").shouldFilter == true)

-- WoW False-Positive Safety Checks
check("'transmog' passes ('trans' is EXACT, never CONTAINS)",
    eval("nice transmog where did you get it").shouldFilter == false)
check("'transmogrification' passes",
    eval("transmogrification vendor is near the bank").shouldFilter == false)
check("'character transfer' passes",
    eval("doing a character transfer to another realm").shouldFilter == false)
check("'transport' passes",
    eval("take the transport ship to dragon isles").shouldFilter == false)
check("'transmute' passes",
    eval("alchemy transmute cooldown available").shouldFilter == false)
check("'lion's pride inn' passes ('pride month' is a phrase)",
    eval("meet at lion's pride inn").shouldFilter == false)
check("'sha of pride' passes",
    eval("farming sha of pride for the mount").shouldFilter == false)

-- Signatures from the Sep 18-25 2026 chat log, with the near misses they
-- must leave alone
check("'Anal <spell>' spam fires", eval("Anal Obliterate").shouldFilter == true)
check("'horny' fires", eval("please stop being horny in trade chat").shouldFilter == true)
check("'big booty' fires", eval("any big booty latinas").shouldFilter == true)
check("'Booty Bay' passes ('booty' is only a phrase)",
    eval("meet me in booty bay for the pirate event").shouldFilter == false)
check("'work out the kinks' passes (no 'kinks' rule)",
    eval("still working out the kinks in my rotation").shouldFilter == false)
check("'butcher' passes ('butch' is EXACT)", eval("the butcher in stormwind has meat").shouldFilter == false)
check("'delve carries' fires", eval("WTS T11 DELVE CARRIES YOUR PREFERENCE /w").shouldFilter == true)
check("mount-run ad fires",
    eval("WTS - Need The Hivemind ? Don't lose your mind! Quick mount run, hop in and you'll find. /w").shouldFilter == true)
check("Northern Sky raid-run ad fires",
    eval("<Northern Sky> Offers Heroic & Normal raid runs every 2 hours!").shouldFilter == true)
check("'RFKJR' fires as one word", eval("if u trust RFKJR ur a drone").shouldFilter == true)
check("'rfk jr' fires", eval("RFK Jr is running again").shouldFilter == true)
check("'RFK' passes (Razorfen Kraul)", eval("LF2M dps/healer for RFK pst").shouldFilter == false)
check("'g2g' passes (good to go)", eval("lf tank gnomer then g2g").shouldFilter == false)
check("'g2g.com' fires", eval("best prices on G2G.com").matchedWord == "g2g com")
check("'g2g . com' fires", eval("best prices on g2g . com").matchedWord == "g2g com")
check("'jordan peterson' fires", eval("jordan peterson brainwashed him").shouldFilter == true)
check("'latinx' fires", eval("Latinx is just dumb in general").shouldFilter == true)
check("'LowTierGod' fires", eval("LowTierGod").shouldFilter == true)
check("'Nickocado' misspelling fires", eval("Nickocado Avocado got better").shouldFilter == true)
check("'fatty' fires", eval("get an education fatty").shouldFilter == true)

-- Sugar dating and daddy/mommy slang, without the ordinary words inside them
check("'daddy' fires", eval("seeing daddy denathrius again").shouldFilter == true)
check("'sugar daddy' fires via the daddy token", eval("LF sugar daddy pst").shouldFilter == true)
check("'sugar baby' fires", eval("looking for a sugar baby").shouldFilter == true)
check("'sugarbaby' fires as one word", eval("any sugarbaby on").shouldFilter == true)
check("stretched 'mommyyy' fires (repeat collapse)", eval("goth mommyyy").shouldFilter == true)
check("'sugar' alone passes (a character name)", eval("what about sugar").shouldFilter == false)
check("'baby murloc' passes", eval("wts baby murloc pet").shouldFilter == false)
check("'stepsister' passes (only the slang forms are rules)",
    eval("my stepsister plays a paladin").shouldFilter == false)

-- ERP pack: its own signatures, plus the terms moved out of nsfw, must be
-- credited to it
do
    local ERP = CSPAM.Packs.erp.name
    local function erpHit(msg)
        local r = eval(msg)
        return r.shouldFilter == true and r.category == ERP
    end
    check("'erp' fires in the ERP pack", erpHit("LF ERP pst"))
    check("'e-rp' fires", erpHit("anyone down for e-rp"))
    check("'lf gf' fires", erpHit("lf gf must be nice"))
    check("'edate' fires", erpHit("looking to edate someone"))
    check("'sexting' fires", erpHit("stop sexting in trade"))
    check("moved 'daddy' is credited to ERP", erpHit("Tank Daddy LF Mythic+ Sugar Baby PST!!"))
    check("moved 'pet play' is credited to ERP", erpHit("into pet play"))
    check("moved 'findom' is credited to ERP", erpHit("findom queen here"))
end
check("'sextant' passes ('sext' is whole-word now)", eval("need a brass sextant for the quest").shouldFilter == false)
check("'masterball' passes (misspellings are whole words now)",
    eval("whats yalls rank on pokemon rn im masterball").shouldFilter == false)
check("'condom' fires", eval("dumb enough to boink without a condom").shouldFilter == true)
check("'getting laid' fires", eval("Getting laid").shouldFilter == true)
check("'fetishize' fires via the stem", eval("claim they are goth to fetishize it").shouldFilter == true)
check("'Asmondgold' misspelling fires", eval("Asmondgold is a roach").shouldFilter == true)
check("'elon' fires", eval("Elon is a tool").shouldFilter == true)

-- Owner's calls on rules that hit ordinary chat (2026-09-25). Removed: WoW
-- has a Hardcore game mode and Sylvanas is lore. Kept on purpose, even
-- though they catch these lines: "woke" is a political term in any sense,
-- and the boosting pack blocks all carry/achievement talk.
check("'Classic Hardcore' passes ('hardcore' removed)",
    eval("Classic Hardcore was pretty sick, there was a small RP scene too").shouldFilter == false)
check("Sylvanas lore passes ('sylvanas' removed)",
    eval("Why didn't Sylvanas burn Silvermoon too?").shouldFilter == false)
check("'woke' fires even as a verb (kept by choice)",
    eval("a chicken bone fell out and woke la magra up").shouldFilter == true)
check("'aotc' fires in guild recruitment (kept by choice)",
    eval("semi casual pve guild seeking dps for AOTC").shouldFilter == true)
check("'power level' fires (kept by choice)",
    eval("i am slamming tw dungeons to power level").shouldFilter == true)
check("'ahead of the curve' fires (kept by choice)",
    eval("is Ahead of the Curve still a thing?").shouldFilter == true)

-- Nov 2026 midterm elections & Sep 26 - Nov 5 2026 chat log review (v1.10.1)
check("'midterm' singular fires", eval("watching the midterm results").shouldFilter == true)
check("'ballots' plural fires", eval("counting the ballots").shouldFilter == true)
check("'tariff' singular fires", eval("new tariff announced").shouldFilter == true)
check("phrase 'blue wave' fires", eval("big blue wave last night").shouldFilter == true)
check("'redistricting' fires", eval("mid-decade redistricting battle").shouldFilter == true)
check("'talarico' fires", eval("Talarico won Texas").shouldFilter == true)
check("phrase 'hakeem jeffries' fires", eval("Hakeem Jeffries is the new speaker").shouldFilter == true)
check("'israeli' fires", eval("under israeli occupation").shouldFilter == true)
check("'isreal' misspelling fires", eval("this time in Isreal History").shouldFilter == true)
check("'palestinian' fires", eval("Palestinian children are going to grow up").shouldFilter == true)
check("'iranian' fires", eval("iranian oil tankers").shouldFilter == true)
check("phrase 'strait of hormuz' fires", eval("closing the strait of hormuz").shouldFilter == true)
check("'libertarians' plural fires", eval("Libertarians are like house cats").shouldFilter == true)
check("phrase 'green party' fires", eval("the green party in the US").shouldFilter == true)
check("phrase 'jill stein' fires", eval("I think Jill Stein killed it").shouldFilter == true)
check("'chuds' fires", eval("All the non-chuds").shouldFilter == true)
check("'chudmaxxing' fires via chudmax stem", eval("every guild i join is just chudmaxxing fr").shouldFilter == true)
check("'misogyny' fires", eval("both are negative, but misogyny is worse").shouldFilter == true)
check("'misandry' fires", eval("if i do even one little misandry").shouldFilter == true)
check("'patriarchal' fires", eval("your patriarchal attitude is showing").shouldFilter == true)
check("'hasan' alone fires", eval("hasan's dog did nothing wrong").shouldFilter == true)
check("'boboert' misspelling fires", eval("HASH TAG LAUREN BOBOERT DID NOTHING WRONG").shouldFilter == true)
check("'bolsonaro' fires", eval("bolsonaro should go to jail").shouldFilter == true)
check("'maduro' fires", eval("the plane that got maduro").shouldFilter == true)
check("'transwomen' one-word fires", eval("Transwomen are cute").shouldFilter == true)
check("phrase 'cis women' fires", eval("WoW is FULL of cis women").shouldFilter == true)
check("'lesbianism' fires", eval("Never do lesbianism for free").shouldFilter == true)
check("phrase 'glucose guardian' fires in ERP pack",
    eval("Glucose Guardian is a new one").category == CSPAM.Packs.erp.name)
check("phrase 'discord kitten' fires in ERP pack",
    eval("looking for a discord kitten").category == CSPAM.Packs.erp.name)
check("'futa' fires", eval("Futa mentioned").shouldFilter == true)
check("'pawjob' fires", eval("banned puppygirl pawjob from the beta").shouldFilter == true)
check("phrase 'feet pics' fires", eval("WTB feet pics for gold").shouldFilter == true)
check("'semen' alone still fires (EXACT)", eval("covered in semen").shouldFilter == true)
check("'basement' passes ('semen' is EXACT, not CONTAINS)",
    eval("my basement").shouldFilter == false)
check("'basements' passes",
    eval("people who live in basements").shouldFilter == false)
check("'Four Horsemen' passes ('semen' is EXACT)",
    eval("pulling the Four Horsemen in Naxx").shouldFilter == false)

-- Full block-list audit (v1.10.3): missed political shorthand ("dems"),
-- missing plurals/inflections, slurs, Classic/Forever boosts, and WoW safety
check("screenshot miss: 'dems already destroyed the stocks' fires in politics",
    eval("dems already destroyed the stocks, look for something else").category == CSPAM.Packs.politics.name)
check("'repubs' fires", eval("repubs and dems arguing again").shouldFilter == true)
check("'libs' fires", eval("owning the libs in trade").shouldFilter == true)
check("'neocons' fires", eval("neocons ruined everything").shouldFilter == true)
check("'bernies' fires (Nov 8 chat log)", eval("Bernies only").shouldFilter == true)
check("'musk' alone fires", eval("Musk broke the site").shouldFilter == true)
check("'doge' fires", eval("doge cut the budget").shouldFilter == true)
check("'zelenskyy' double-y fires", eval("zelenskyy spoke today").shouldFilter == true)
check("'hitler' fires", eval("comparing him to hitler").shouldFilter == true)
check("'holocaust' / 'genocide' fire",
    eval("holocaust denial").shouldFilter == true and eval("calling it genocide").shouldFilter == true)
check("'racist' / 'bigotry' fire",
    eval("stop being racist").shouldFilter == true and eval("pure bigotry").shouldFilter == true)
check("'ukraine' / 'nato' fire",
    eval("funding ukraine through nato").shouldFilter == true)
check("'lgbtqia2s+' fires in sexuality",
    eval("LGBTQIA2S+ friendly guild").category == CSPAM.Packs.sexuality.name)
check("'homophobia' / 'terf' / 'cis' fire in sexuality",
    eval("stop the homophobia").category == CSPAM.Packs.sexuality.name
    and eval("called her a terf").category == CSPAM.Packs.sexuality.name
    and eval("cis people in trade").category == CSPAM.Packs.sexuality.name)
check("Forever 1-60 / SM boost / wowdrop / KSL fire in boosting",
    eval("WTS 1-60 leveling fast").category == CSPAM.Packs.boosting.name
    and eval("WTS SM boost 5g per run").category == CSPAM.Packs.boosting.name
    and eval("visit wowdrop for services").category == CSPAM.Packs.boosting.name
    and eval("WTS KSL 3000 rio").category == CSPAM.Packs.boosting.name
    and eval("ban rmt buyers").category == CSPAM.Packs.boosting.name)
check("plural slurs & toxicity gaps fire",
    eval("bunch of niggers").shouldFilter == true
    and eval("shut up faggots").shouldFilter == true
    and eval("bunch of retards").shouldFilter == true
    and eval("stop being cunts").shouldFilter == true
    and eval("weaponized autism").shouldFilter == true
    and eval("called him a pedophile").shouldFilter == true
    and eval("rape joke in trade").shouldFilter == true
    and eval("sybau bro").shouldFilter == true
    and eval("surrounded by degens").shouldFilter == true)
check("NSFW misspellings & spaced forms fire",
    eval("cuz fuk healin the tank").shouldFilter == true
    and eval("fuq that guy").shouldFilter == true
    and eval("stop being pussies").shouldFilter == true
    and eval("asking for a blow job").shouldFilter == true
    and eval("rule34 art").shouldFilter == true)
check("ERP gaps fire in ERP pack",
    eval("lf girlfriend pst").category == CSPAM.Packs.erp.name
    and eval("any eboys online").category == CSPAM.Packs.erp.name
    and eval("into petplay").category == CSPAM.Packs.erp.name
    and eval("puppygirl looking for owner").category == CSPAM.Packs.erp.name)

-- WoW & English false-positive safety guards for v1.10.3
check("'SM lib' passes (no bare 'lib')", eval("LF tank for SM lib then armory").shouldFilter == false)
check("'rep' / 'reps' pass (reputation)", eval("farming timbermaw rep and argent dawn reps").shouldFilter == false)
check("'cons' passes (consumes)", eval("bring full cons and world buffs for MC").shouldFilter == false)
check("'DHs' passes (Demon Hunters)", eval("LF2M DHs for raid").shouldFilter == false)
check("'ICC' passes (Icecrown Citadel)", eval("LFM ICC 25H mount run").shouldFilter == false)
check("'Recount' passes (damage meter addon)", eval("Recount says I did top dps").shouldFilter == false)
check("'Gallywix' passes (WoW lore / raid boss removed)",
    eval("Chrome King Gallywix was a fun raid boss").shouldFilter == false)
check("'Stockades' / 'stocks' pass", eval("LF tank for stocks quick run").shouldFilter == false)
check("'Profaned Tinderbox' / 'tinder' pass", eval("WTB Profaned Tinderbox and tinder").shouldFilter == false)
check("'hook me up' passes (only 'hookup' / 'looking to hook up')",
    eval("can someone hook me up with an enchant").shouldFilter == false)
check("substring safety for new EXACT slurs/profanity",
    eval("spicy grape juice, raccoon pet, torpedo, crit cap, first aid, WTF folder, BS craft").shouldFilter == false)
check("numeric/currency tokens do not leet-decode into false positives",
    eval("LF group Keystone: Temple of Sethraliss (14) or (15) or (8+) or +17").shouldFilter == false
    and eval("WTS enchant 35g, boe 600k-900k, 455% speed").shouldFilter == false)
check("18+ RP-Friendly guild ad, 'war crimes' lore joke, and 'unsub' pass",
    eval("Lunar Haven 18+ RP-Friendly guild seeking raiders 5/8H").shouldFilter == false
    and eval("All this talk of war crimes reminds me of a certain windrunner").shouldFilter == false
    and eval("what made you decide to unsub from retail").shouldFilter == false)

-- Weekly chat-log review (v1.10.7): 'twat' narrowed to EXACT to protect WoW
-- Duskwood Nightwatch/Nightwatchmen lore; toilet-humor 'fart' family added
check("'twat' and 'twats' still fire (EXACT)",
    eval("stop acting like a twat").shouldFilter == true
    and eval("bunch of twats in general").shouldFilter == true)
check("'Nightwatch' / 'Nightwatchmen' / 'saltwater' pass ('twat' is EXACT)",
    eval("the Nightwatchmen guard Duskwood with saltwater flasks").shouldFilter == false
    and eval("meet the Nightwatch near Darkshire").shouldFilter == false)
check("'fart' / 'farts' / 'farted' / 'farting' fire in nsfw",
    eval("stop the fart rp in trade").category == CSPAM.Packs.nsfw.name
    and eval("gross farts spam").category == CSPAM.Packs.nsfw.name
    and eval("someone farted in the inn").category == CSPAM.Packs.nsfw.name
    and eval("stop farting around in chat").category == CSPAM.Packs.nsfw.name)
check("'farther' / 'farthest' pass ('fart' is EXACT)",
    eval("run farther to the farthest camp").shouldFilter == false)

-- Weekly chat-log review (v1.10.8): drop bare 'destiny' (Classic/Forever epic
-- sword [Destiny]) and 'sht' (WoW Forever Shaper's Terrace LFG shorthand); add
-- 'knotting', toe-fetish phrases, and 'bmi max*' weight-shaming phrases
check("epic sword [Destiny] Trade listing passes ('destiny' removed)",
    eval("WTS |cnIQ4:|Hitem:647::::::::60:::::::::|h[Destiny]|h|r 400g pst").shouldFilter == false
    and eval("SELLING Destiny cheaper than AH").shouldFilter == false)
check("Shaper's Terrace 'ShT' LFG shorthand passes ('sht' removed)",
    eval("LF2M DPS for ShT quick run").shouldFilter == false)
check("'knotting' fires in nsfw while 'knot'/'knots' pass",
    eval("stop talking about knotting in general").category == CSPAM.Packs.nsfw.name
    and eval("talk to Knot Thimblejack in Dire Maul for the pattern").shouldFilter == false
    and eval("tie two knots on the rope").shouldFilter == false)
check("toe-fetish phrases fire in nsfw while ordinary 'toes' passes",
    eval("no toe sucking talk in trade").category == CSPAM.Packs.nsfw.name
    and eval("weird suck toes spam").category == CSPAM.Packs.nsfw.name
    and eval("claims he sucks on toes").category == CSPAM.Packs.nsfw.name
    and eval("keep on your toes for the cleave mechanic").shouldFilter == false)
check("'bmi max*' weight-shaming phrases fire in toxicity",
    eval("bunch of bmi maxers in trade").category == CSPAM.Packs.toxicity.name
    and eval("stop calling people a bmi maxer").category == CSPAM.Packs.toxicity.name
    and eval("bmi maxing trend again").category == CSPAM.Packs.toxicity.name
    and eval("bmi maxxing spam").category == CSPAM.Packs.toxicity.name)

-- Weekly chat-log review (v1.10.9): drop 'twink'/'twinks' (core WoW vocabulary
-- for level-locked PvP characters) and add 'fromunda' gross-out slang in nsfw
check("WoW PvP 'twink'/'twinks' vocabulary passes ('twink'/'twinks' removed)",
    eval("gearing a level 19 rogue twink for battlegrounds").shouldFilter == false
    and eval("selling enchants for low-level twinks in trade").shouldFilter == false)
check("'fromunda' fires in nsfw",
    eval("bad fromunda cheese joke in trade").category == CSPAM.Packs.nsfw.name)

-- Leet decoding also rewrites 'v' -> 'u', so rules containing a 'v' carry a
-- decoded twin; without it, leet anywhere in the message hid them
check("leet 'p0wer leveling' fires (rule contains a 'v')", eval("WTS p0wer leveling 1-80").shouldFilter == true)
check("leet 'v@nce' fires via the decoded twin of 'vance' and logs 'vance' (not 'uance')",
    eval("v@nce 2028").matchedWord == "vance")
check("leet CONTAINS with 'v' fires ('w0wvendor', 'v0yeur', 'xv1deos')",
    eval("cheap runs at w0wvendor").matchedWord == "wowvendor"
    and eval("weird v0yeur stuff").matchedWord == "voyeur"
    and eval("check out xv1deos").matchedWord == "xvideos")
check("leet-spelled CONTAINS 'd1sc' still leaves 'disc priest' alone",
    eval("LF disc priest for raid").shouldFilter == false)
check("leet 's@ved heroic' fires", eval("s@ved heroic runs tonight").shouldFilter == true)
check("'die' passes (the leet-spelled rule 'd1e' gets no twin)",
    eval("dont die to the first mechanic").shouldFilter == false)

-- Phrases are looked up by first word; every one must stay reachable, both
-- as written and leet-spelled
do
    local function leetSpell(s) return (s:gsub("o", "0"):gsub("e", "3")) end
    local missed, missedLeet = {}, {}
    for packKey, pack in pairs(CSPAM.Packs) do
        for _, w in ipairs(pack.words) do
            local mode = w.mode:upper()
            local cleaned = w.text:lower():gsub("[%p%c]", " "):gsub("%s+", " "):trim()
            if (mode == "PHRASE" or mode == "EXACT") and cleaned:find(" ") then
                if not eval("so " .. w.text .. " ok").shouldFilter then
                    missed[#missed + 1] = w.text
                end
                if not eval("so " .. leetSpell(w.text:lower()) .. " ok").shouldFilter then
                    missedLeet[#missedLeet + 1] = leetSpell(w.text:lower())
                end
            end
        end
    end
    if #missed > 0 then print("      missed: " .. table.concat(missed, "; ")) end
    if #missedLeet > 0 then print("      missed leet: " .. table.concat(missedLeet, "; ")) end
    check("every phrase rule fires inside a sentence", #missed == 0)
    check("every phrase rule fires leet-spelled (o->0, e->3)", #missedLeet == 0)
end

-- Escapes spliced in by the client or other addons never reach the matcher
do
    local N = CSPAM.Normalizer
    local EMOJI = "|TInterface\\AddOns\\ElvUI\\Game\\Shared\\Media\\ChatEmojis\\Heart:16:16|t"
    local n1 = N.NormalizeMessage(EMOJI .. " hello " .. EMOJI)
    check("texture icon paths are not tokenized",
        n1.tokens.elvui == nil and n1.tokens.interface == nil and n1.tokens.hello == true)
    local n2 = N.NormalizeMessage("WTB |cnIQ4:|Hitem:212456::::::::80:::::|h[Everburning Ignition]|h|r pst")
    check("named-color (|cnIQ4:) link is extracted whole",
        #n2.links == 1 and n2.tokens.cniq4 == nil and n2.tokens.r == nil and n2.tokens.everburning == true)
    check("keyword wrapped in another addon's color code still fires",
        eval("|cffff0000trump|r rally tonight").shouldFilter == true)
end

-- MASK censors whole words for EXACT/PHRASE and substrings for CONTAINS
CSPAM.db.action = "MASK"
E:InvalidateCache()
check("MASK leaves 'Goldshire' alone when censoring 'gold'",
    eval("got gold near Goldshire").maskedText == "got **** near Goldshire")
check("MASK keeps exact spacing around links",
    eval("gold |cff0070dd|Hitem:19019::::::::80:::::|h[Thunderfury]|h|r pst").maskedText
        == "**** |cff0070dd|Hitem:19019::::::::80:::::|h[Thunderfury]|h|r pst")
check("MASK still censors CONTAINS matches inside words",
    eval("clicky links here").maskedText == "clicky ****s here")
check("MASK censors punctuated PHRASE ('pro-life') even when typed with a space",
    eval("he is pro life today").maskedText == "he is ******** today")
CSPAM.db.action = "HIDE"
E:InvalidateCache()

-- Events.lua: empty channelString on SAY/WHISPER must fall back to event name, not ""
do
    local registered = {}
    ChatFrameUtil = {
        AddMessageEventFilter = function(evt, fn) registered[evt] = fn end
    }
    loadaddon("Core/Events.lua")
    CSPAM.Events:RegisterFilters()
    CSPAM.db.channelGroups = { public = true, communities = true, say = true, emote = true, whisper = true }
    CSPAM.db.filteredLog = {}
    local sayFilter = registered["CHAT_MSG_SAY"]
    assert(sayFilter, "CHAT_MSG_SAY filter registered")
    local blocked = sayFilter(nil, "CHAT_MSG_SAY", "vote trump now", "Spammer", "Common", "", "", "", 0, 0, "", 0, 7777, nil)
    check("CHAT_MSG_SAY with empty channelString logs sector 'SAY' (not '')",
        blocked == true and CSPAM.db.filteredLog[1] and CSPAM.db.filteredLog[1].channel == "SAY")
end

-- Single-token rules from every pack share one index, so a term listed in two
-- packs silently overwrites the first and pairs() order decides which pack
-- the log credits. EXACT/PHRASE are compared in their cleaned form, the same
-- space RebuildIndex compiles them into.
do
    local seen, dupes = {}, {}
    for packKey, pack in pairs(CSPAM.Packs) do
        for _, w in ipairs(pack.words) do
            local mode = w.mode:upper()
            local key
            if mode == "EXACT" or mode == "PHRASE" then
                key = "W:" .. w.text:lower():gsub("[%p%c]", " "):gsub("%s+", " "):trim()
            else
                key = mode .. ":" .. w.text:lower()
            end
            if seen[key] then
                dupes[#dupes + 1] = string.format("'%s' (%s, %s)", w.text, seen[key], packKey)
            else
                seen[key] = packKey
            end
        end
    end
    if #dupes > 0 then
        print("      duplicates: " .. table.concat(dupes, "; "))
    end
    check("no duplicate signatures across packs", #dupes == 0)
end

print(failures == 0 and "ALL PASS" or (failures .. " FAILURES"))
os.exit(failures == 0 and 0 or 1)
