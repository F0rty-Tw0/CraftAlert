local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")

-- Words of armor names that no tailor, enchanter or other common crafter makes: "WTB Lionheart Helm" and
-- "helm of valor" ask for that one item, so their slot word is no request for just any helm (user report
-- 2026-12-28). A name with 's stands here in every way chat writes it. Classic and Forever only: Retail
-- tailors make items with some of these words, such as Martyr's Gloves. Plain words that are also a name
-- ("rocket boots", "steel belt") are left out on purpose.
local ItemNames = {}

local gmatch, upper = string.gmatch, string.upper
local pairs, ipairs = pairs, ipairs
local tokens, BreakBefore = Tokenizer.tokens, Tokenizer.BreakBefore

local names = {}
-- Item names of drops, rewards and armor sets, then materials whose armor only smiths and leatherworkers make.
for word in
  gmatch(
    [[accuria adamantium alizabeth alizabeth's alizabeths archimtiros archimtiros' armswake atal'ai avenguard backusarian
  balzaphon batskin battlecaller battlechaser battlechaser's battlechasers beasthide beaststalker beaststalker's
  beaststalkers bileblister blackskull blackveil bloodclot bloodfang bloodmail bloodmoon bloodsoul bonescythe
  bonespike bramblewood brigam broodwatcher broodwatcher's broodwatchers cadaverous cainwyn calisea chillsteel
  chimeric chiselbrand civinad cloudkeeper cloudrunner clutchlord clutchlord's clutchlords confessor confessor's
  confessors corehound corpselight crocscale crushridge cryptstalker darkmantle darkrune darksoul darkwater
  dawnbringer deadwalker deathbone deathdealer deathdealer's deathdealers deathguard deathguard's deathguards
  deathmist deepdive deepfury deeprock demoniac demoniac's demoniacs demonskin denwatcher denwatcher's denwatchers
  devilcore direwing doomcaller doomcaller's doomcallers doomguard doomhide dracorian dragonclaw dragonheart
  dragonhide dragonrider dragonskin dragonstalker dragonstalker's dragonstalkers drakeclaw drakefire dreadmist
  dreadnaught dreamhide dreamsinger dreamwalker dregmetal dunestalker dunestalker's dunestalkers duskbat earthfury
  earthpower earthshatter earthshatterer earthslag ebonsteel edgemaster edgemaster's edgemasters elderwild elementium
  enigma eyestalk featherskin felheart feralheart feralsurge firebane firemane firemaw firemoss flameguard flameseer
  flamestrider flamewaker flamewalker flatmail fleetfoot fleshhide fletcher fletcher's fletchers flintrock freethinker
  freethinker's freethinkers furen furen's furens genesis giantstalker giantstalker's giantstalkers glory goregasher
  graverot grimstitch grovekeeper grovekeeper's grovekeepers gustwoven haruspex haruspex's haruspexs herod herod's
  herods heroism hillman hillman's hillmans hivethrasher hivethrasher's hivethrashers horusath icebane icemail ironaya
  ironaya's ironayas ironvine judgement jumanza justicar justicar's justicars justice kayser kayser's kaysers kodohide
  lamellar lavacrest lawbringer lightforge linkmail lionheart lizardhide lizardscale lorekeeper lorekeeper's
  lorekeepers lunarhide madcap madcap's madcaps magiskull magister magister's magisters malfurion malfurion's
  malfurions manastorm mauricio mauricio's mauricios maz'nadir mindsurge mindtear mindthrust mistwalker moonglow
  morlune morlune's morlunes mortarplate mugthol mugthol's mugthols murkwater myrmidon myrmidon's myrmidons necropile
  nemesis netherwind nightbane nightbrace nightscape nightslayer omnicast painweaver parachute petrolspill phytoskin
  pilferer pilferer's pilferers plagueheart plaguehound postmaster postmaster's postmasters prophecy qirajihide
  quickdraw rainstrider razorbramble razorsteel redemption revanchion ritssyn ritssyn's ritssyns rockfury rockgrip
  rockridge rodrigo rodrigo's rodrigos rotgrip sandstalker sapphiron scalegut seafury searingscale shadefiend
  shadewood shadowcraft shadowhide shadowskin shalehusk sheepshear shieldplate silvershell skibi skibi's skibis
  skullance skullflame skullplate skullsmoke skyforged skyfury skyshroud slaghide slamshot slashclaw slimescale
  slitherscale soulforge southwind sparkleshell spellshock spiritcaller spiritshroud spitfire splinthide spritecaster
  starsight stonebark stonefist stoneform stonegrip stonerender stoneshield stoneweaver stormbringer stormcaller
  stormcaller's stormcallers stormrage stormseeker stormseeker's stormseekers stormshroud stronghold suede sulfuras
  sunderseer sutarn sutarn's sutarns swampwalker swiftwalker tanglemoss tearfall thorbia thorbia's thorbias thorsen
  thoughtcast thunderbrow thuzadin tigerhide tigerstrike transcendence tressermane tristam trueaim truestrike valor
  vek'lor vek'lor's vek'lors vek'nilash vigorsteel vindicator vindicator's vindicators warder warder's warders
  warstrife wasphide wastewalker wastewalker's wastewalkers wavefront whisperwalk whitesoul wildheart wildstalker
  wildstalker's wildstalkers windraveled windreaver windrunner windseeker windseeker's windseekers windshear wolfclaw
  wolfrunner wolfshead wolfshear wormhide wraithplate wyrmhide wyrmtongue yorgen zanzil zanzil's zanzils
  azerothium devilsaur dragonscale frostsaber ironfeather mithril scorpid warbear]],
    "%S+"
  )
do
  names[word] = true
end
ItemNames.words = FlavorCompat.isRetail and {} or names

-- The slot words a name can stand beside -> what they become in the token buffer: as long, so token positions
-- hold, and not lowercase, so no step knows them. Not the everyday words ("lionheart, back in 5"), which ask for
-- nothing by themselves, nor bags and weapons.
local notWorn = { bag = true, bags = true, ["1h"] = true, ["2h"] = true, offhand = true }
local hiddenSlots = {}
for _, words in pairs(Slang.slots) do
  for _, word in ipairs(words) do
    if not (Slang.everydaySlot[word] or notWorn[word]) then
      hiddenSlots[word] = upper(word)
    end
  end
end

-- "agility on my devilsaur gloves", "enchant for lionheart helm": the customer has the item and wants
-- something done to it, so the slot word counts. "on" and "my" say so from further away as well ("on
-- my black dragonscale helm"); "someone to make lionheart helm" does not, nor does the "for" of "looking for
-- lionheart helm", "crafter for lionheart helm" or "mats for lionheart helm".
local ownedNear = { on = true, onto = true, my = true, to = true, ["for"] = true }
local ownedFar = { on = true, onto = true, my = true }
local asksFor = {}
for word in gmatch("looking searching seeking much crafter crafters maker mats materials recipe plans pattern", "%a+") do
  asksFor[word] = true
end
local OWNED_REACH = 3

local function isOwned(first)
  for k = first - 1, first - OWNED_REACH, -1 do
    if k < 1 or BreakBefore(k + 1) then
      return false
    elseif (k == first - 1 and ownedNear or ownedFar)[tokens[k]] then
      return not (tokens[k] == "for" and asksFor[tokens[k - 1]] and not BreakBefore(k))
    end
  end
  return false
end

-- Whether a recipe of an enabled crafter has the word: that crafter wants to hear of it.
local function isForeign(index, word)
  return names[word] == true and not index.madeNames[word]
end

-- Whether the slot word at tokens[i] belongs to such a name, with no punctuation between: "lionheart helm",
-- "helm of valor", "belt of the magister".
local function isNamed(index, i)
  if isForeign(index, tokens[i - 1]) and not BreakBefore(i) then
    return not isOwned(i - 1)
  elseif tokens[i + 1] ~= "of" or BreakBefore(i + 1) then
    return false
  end
  local at = tokens[i + 2] == "the" and i + 3 or i + 2
  return isForeign(index, tokens[at]) and not (BreakBefore(i + 2) or (at > i + 2 and BreakBefore(at)) or isOwned(i))
end

-- Index build: index.madeNames[word] = true for each of the words in a recipe of an enabled crafter.
-- list: { { name = "lowercase name" }, ... }.
function ItemNames.Build(index, list, pause)
  index.madeNames = {}
  if FlavorCompat.isRetail then
    return
  end
  for _, item in ipairs(list) do
    for word in gmatch(item.name, Tokenizer.WORD) do
      if names[word] then
        index.madeNames[word] = true
      end
    end
    pause()
  end
end

local hiddenAt, hiddenWords, hiddenCount = {}, {}, 0

-- Takes the slot words of such names out of the token buffer; Show puts them back. Not in a line that names a
-- profession: that crafter may make the item.
function ItemNames.Hide(index, count)
  hiddenCount = 0
  for i = 1, count do
    if index.professionKeys[tokens[i]] then
      return
    end
  end
  for i = 1, count do
    local word = tokens[i]
    if hiddenSlots[word] and isNamed(index, i) then
      hiddenCount = hiddenCount + 1
      hiddenAt[hiddenCount], hiddenWords[hiddenCount] = i, word
    end
  end
  for n = 1, hiddenCount do
    tokens[hiddenAt[n]] = hiddenSlots[hiddenWords[n]]
  end
end

function ItemNames.Show()
  for n = 1, hiddenCount do
    tokens[hiddenAt[n]] = hiddenWords[n]
  end
  hiddenCount = 0
end

ns.ItemNames = ItemNames
return ItemNames
