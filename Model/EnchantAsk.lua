local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Amounts = ns.CannotMakeAmounts or require("CraftAlert.Model.CannotMakeAmounts")
local Talk = ns.CannotMakeTalk or require("CraftAlert.Model.CannotMakeTalk")
local PhraseMatch = ns.PhraseMatch or require("CraftAlert.Model.PhraseMatch")

-- Forever: enchants asked for by amount, stat and slot ("LF 16sp bracer", "LF 70 armor cloak"). Players
-- write the amount of the effect text, which no recipe name holds, so without this step the slot word
-- alone went to the tailor (user complaint 2026-12-28).
-- Build side: Given, for CannotMakeLookup. Hot path: Find and EndsAt read the Tokenizer buffers, Hide
-- changes the token buffer until Show; no table or closure per line.
local EnchantAsk = {}

local ipairs, pairs, tonumber = ipairs, pairs, tonumber
local byte, find, gsub, lower, match, upper = string.byte, string.find, string.gsub, string.lower, string.match, string.upper
local max, min = math.max, math.min
local tokens, BreakBefore, JoinedBefore = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.JoinedBefore
local set, slotClass, handSide, family, canon = Words.Set, Words.slotClass, Words.handSide, Words.family, Words.canon
local offers = Words.offers
local OpenBefore = Tokenizer.OpenBefore
local HandPair, NumberThenStat, StatThenNumber = Amounts.HandPair, Amounts.AskedNumberThenStat, Amounts.StatThenNumber
local filler = Talk.filler

local ENCHANTING = Words.ENCHANTING
local MAX_SLOTS = 8 -- the slot words read per line: a longer list is no clear want, and this bounds the cost
local MAX_DETAILS = 16 -- the words of a line Hide asks isDetail about
local MIN_AMOUNT = 3 -- "2 healing gloves" may be two pairs, so a smaller number needs an enchant that gives it

-- The slots each stat has enchants for, known here or not, on Forever or in the original game: customers
-- also ask for those that Forever lacks ("100 mana chest"). "weapon" stands for one- and two-handers.
local slotsOf = {
  sp = set("bracer gloves weapon shield necklace"),
  healing = set("bracer gloves weapon shield necklace"),
  armor = set("cloak shield"),
  defense = set("bracer cloak shield necklace"),
  stamina = set("boots bracer chest shield"),
  intellect = set("bracer chest weapon offhand"),
  agility = set("boots bracer cloak gloves weapon necklace"),
  strength = set("bracer gloves weapon necklace"),
  spirit = set("boots bracer weapon shield offhand"),
  stats = set("chest"),
  mana = set("chest"),
  health = set("chest"),
  mp5 = set("bracer"),
  resistance = set("cloak"),
  ["fire resistance"] = set("cloak"),
  ["nature resistance"] = set("cloak"),
  ["shadow resistance"] = set("cloak"),
  ["arcane resistance"] = set("cloak"),
  ["frost resistance"] = set("cloak shield"),
  threat = set("cloak gloves"),
  dodge = set("cloak"),
  stealth = set("cloak"),
  herbalism = set("gloves"),
  mining = set("gloves"),
  skinning = set("gloves"),
}
-- Stat words that name an enchant without a number. Any other stat may then describe gear ("LF healing gloves").
-- Given finds the known ones by these words in their names; only mp5 has an amount to read.
local bareStats = { mp5 = "mp5", threat = "threat", subtlety = "threat", dodge = "dodge", stealth = "stealth" }
-- The words of a stat of two words ("spell power", "fire res").
local firstWords = set("spell all fire nature frost shadow arcane")
local lastWords = set("power damage dmg spells stats res resist resists resistance resistances")
-- One lookup per token of a line: the words a stat may start or end with, and the words slotAt reads.
local startsStat, endsStat, slotWords = {}, {}, {}
for word in pairs(firstWords) do
  startsStat[word] = true
end
for word in pairs(lastWords) do
  endsStat[word] = true
end
for _, words in ipairs({ family, canon }) do
  for word in pairs(words) do
    if family[canon[word] or word] then
      startsStat[word], endsStat[word] = true, true
    end
  end
end
for _, words in ipairs({ slotClass, handSide }) do
  for word in pairs(words) do
    slotWords[word] = true
  end
end
-- The slots an enchant goes on by the word that names its stat, also for one without an amount ("resist
-- cloak", "herb gloves"). "Fire res" and "holy dmg" are told by their last word.
local slotsOfWord = {
  herb = slotsOf.herbalism,
  absorb = set("chest"),
  absorption = set("chest"),
  protection = set("cloak shield"),
  haste = set("gloves"),
  riding = set("gloves"),
  fishing = set("gloves"),
  holy = set("gloves"),
  skill = set("gloves"), -- "riding skill gloves"
  speed = set("boots"),
  runspeed = set("boots"),
  ac = slotsOf.armor,
}
for word, stat in pairs(bareStats) do
  slotsOfWord[word] = slotsOf[stat]
end
for word in pairs(endsStat) do
  slotsOfWord[word] = slotsOf[family[canon[word] or word]] or (find(word, "^res") and slotsOf.resistance or slotsOf.sp)
end
-- The damage of one school -> its stat in Given. Only an amount that a known enchant gives is an ask for one
-- ("20 holy dmg on gloves"): "20 nature gloves" may be gear. The words that may follow the school, and those
-- after which it is a resistance.
local schoolDamage = {
  fire = "fire dmg",
  frost = "frost dmg",
  shadow = "shadow dmg",
  arcane = "arcane dmg",
  nature = "nature dmg",
  holy = "holy dmg",
}
local damageWords, resistWords = set("power damage dmg"), set("res resist resists resistance resistances")
local NO_SLOTS = {}
-- What may stand between an amount and its slot ("16 sp enchant on my bracer"). Any other word may start
-- another thought or name another slot ("30 sp helm and gloves").
local reach = set("to on onto for of a an the my your enchant enchants enchantment enchantments ench")
-- "20 healing potions" after a slot word is no enchant.
local goods = set("potion potions pot pots elixir elixirs oil oils kit kits")
-- Slot words that name gear as often as an enchant: a lead for them needs an enchant that gives the amount.
local gearWords = set("robe")
-- "LF lvl 40 healing gloves": the number behind one of these is a level, no amount.
local levelWords = set("lvl level lv ilvl req")
-- The customer's own things: "for my robe", "on my leather gloves", "the shards are in my bag".
local ownBefore = set("on for to in")
local articles = set("a an the")
local bagWords = set("bag bags")
-- "My bags" are the customer's own only behind one of the first, before one of the second or as the pay: "in my linen
-- bag", "my bags are full". Any other may be one to be made: "get my bag made", "craft me my bags".
local bagHolders, bagStates = set("in on from inside"), set("is are r full")
local bagMaterials = set("linen wool woolen silk mageweave runecloth netherweave frostweave mooncloth felcloth")
-- "Mats in bags", "got it all in the bag": what is kept in a bag. "Interested in bags" and "skilled in bags" want one.
local keptThere = set("mats mat materials material reagents reagent shards stuff everything all it them ready already are is")
local payFill = set("gold silver money coin coins cash") -- "bags of gold for tip"
-- "Tip a bag", "pay with my bags": the bag is the pay.
local payWords = set("pay paying tip tipping trade trading give giving")
-- "Will pay a bag crafter" is no pay in bags.
local crafterWords = set("crafter maker tailor")
-- "Gloves and cloak crafted", "make me some gloves and cloak": pieces to be made, no slots for an enchant.
local madeWords, makeWords = set("made crafted sewn tailored"), set("craft crafting make making sew sewing")
local makeLinks = set("me some a my new")
-- Weapon kinds are gear of a smith; only "weapon" and the hand words name the slot, but see weaponKindAsk.
local weaponNouns = Slang.weaponNouns
local kindLinks = set("on onto to for my your")
-- "Back" is the cloak only behind an amount and one of these: "5 agi on back" (slotAt).
local backLinks = set("on to for")
slotWords.back = true

-- The last ask Find returned: its tokens, and the slot's.
EnchantAsk.first, EnchantAsk.last, EnchantAsk.slotFirst, EnchantAsk.slotLast = 0, 0, 0, 0
-- After "near": nobody can tell whether a known enchant gives what one of the asks wants, so it is no proof
-- that nobody here does.
EnchantAsk.isDoubtful = false
-- For Hide: the tokens of every ask Find read, per ask the slots its stat has enchants for, whether one is
-- for a weapon, and the tokens of an ask that may be gear.
local askTokens, askTokenCount = {}, 0
local askSlots, askCount = {}, 0
local isForWeapon = false
local gearFirst, gearLast = 0, 0
-- hiddenAt[n], hiddenWord[n]: what Hide took out of the token buffer.
local hiddenAt, hiddenWord, hiddenCount = {}, {}, 0

-- "14 to all resistances", "resistance to fire by 10", "12 Fire Resistance", "4 mana every 5 seconds".
-- text: in small letters. fn(stat, amount).
local function eachMore(text, fn)
  local function note(stat, n)
    if n then
      fn(stat, tonumber(n))
    end
  end
  if find(text, " mana ", 1, true) then
    note("mp5", match(text, "(%d+) mana every") or match(text, "(%d+) mana per"))
  end
  if find(text, " damage by up to ", 1, true) then
    local kind, damage = match(text, "(%a+) damage by up to (%d+)")
    note(schoolDamage[kind], schoolDamage[kind] and damage)
  end
  if not find(text, "resist", 1, true) then
    return -- most texts: spares the searches below
  end
  note("resistance", match(text, "(%d+) to all resistances") or match(text, "resistance to all schools of magic by (%d+)"))
  for school, stat in pairs(Words.schools) do
    note(stat, match(text, "(%d+) " .. school .. " resistance") or match(text, "resistance to " .. school .. " by (%d+)"))
  end
end

-- Marks every stat word of an enchant's name.
local function noteStats(stats, suffix)
  for word, stat in pairs(family) do
    if find(" " .. suffix .. " ", " " .. word .. " ", 1, true) then
      stats[stat] = true
    end
  end
end

-- The recipes of a stat on a slot in given (see Given), made at the first ask.
local function recipesOf(given, stat, slot)
  local bySlot = given[stat] or {}
  local ids = bySlot[slot] or { most = 0 }
  given[stat], bySlot[slot] = bySlot, ids
  return ids
end

-- "Dodge", "Greater Stealth": notes a known enchant whose name says a stat that is asked for without an amount.
local function noteBare(given, slot, suffix, id)
  for word, stat in pairs(bareStats) do
    if find(" " .. suffix .. " ", " " .. word .. " ", 1, true) then
      local ids = recipesOf(given, stat, slot)
      ids.best = max(ids.best or 0, id)
    end
  end
end

-- What the known enchants give, for the build of CannotMakeLookup. known: CannotMakeKnown.Read's list;
-- texts: [recipeID] = effect text. → [stat][recipe slot] = { [amount] = recipeID, best = recipeID, most = amount }.
-- An enchant that only sometimes works ("often when ...") gives no stat, and one with healing in its name
-- answers no request for spell power (the user's rule, 2026-12-27).
-- Second result: [stat] = true for each stat in the name of a known "Enchant Weapon" whose text the game
-- has not sent yet, so nobody can tell what it gives.
function EnchantAsk.Given(known, texts, pause)
  local given, unread = {}, {}
  for _, row in ipairs(known) do
    local slot, suffix = nil, nil
    if row.prof == ENCHANTING then
      slot, suffix = Words.EnchantParts(row.name)
    end
    local text = slot and texts and texts[row.id]
    if slot == "weapon" and not Words.IsLoaded(text) then
      noteStats(unread, suffix)
    end
    if slot then
      noteBare(given, slot, suffix, row.id)
    end
    if text and slot and suffix and Words.IsLoaded(text) and not find(text, "often", 1, true) and not find(text, "chance", 1, true) then
      local heals = find(suffix, "healing", 1, true) ~= nil
      local function note(stat, n)
        if heals and stat == "sp" then
          return
        end
        local ids = recipesOf(given, stat, slot)
        ids[n] = max(ids[n] or 0, row.id) -- two of one amount: the same one on every build
        if n >= ids.most then
          ids.most, ids.best = n, ids[n]
        end
      end
      text = gsub(lower(text), "2h weapon", "weapon") -- its 2 is no amount
      Words.EachStrict(text, note)
      eachMore(text, note)
    end
    pause()
  end
  return given, unread
end

-- "digits" for "16", "unit" for "16sp"; nil for a word, for the hand words "1h" and "2h", and for the
-- "1H" and "2H" that Matcher leaves for a time.
local function numberKind(token)
  local first = token and byte(token, 1)
  if not first or first < 48 or first > 57 or slotClass[token] or byte(token, -1) == 72 then
    return nil
  end
  return tonumber(token) and "digits" or "unit"
end

-- The amount that ends at tokens[k]: "16sp", "16 spell power", "sp 16", or a stat that needs none
-- ("dodge"). → its first token, stat, amount or nil; or nil. Here and in amountStartingAt the word tables
-- are asked first: the readers of Amounts search the line, too slow for every "1h" of a long line.
local function amountEndingAt(k)
  local token = tokens[k]
  if token == nil then
    return nil
  end
  local kind = numberKind(token)
  if kind == "unit" then
    local used, stat, n = NumberThenStat(k)
    return used == 1 and k or nil, stat, n
  end
  local isDigits = kind == "digits"
  if isDigits or endsStat[token] then
    for i = k - 1, max(1, k - 2), -1 do
      local used, stat, n = nil, nil, nil
      if not isDigits and numberKind(tokens[i]) then
        used, stat, n = NumberThenStat(i)
      elseif isDigits and startsStat[tokens[i]] then
        used, stat, n = StatThenNumber(i)
      end
      if used and i + used - 1 == k then
        return i, stat, n
      end
    end
  end
  return bareStats[token] and k or nil, bareStats[token], nil
end

-- The amount that starts at tokens[k]. → its last token, stat, amount or nil; or nil.
local function amountStartingAt(k)
  local token = tokens[k]
  if token == nil then
    return nil
  end
  local kind, after = numberKind(token), tokens[k + 1]
  local used, stat, n = nil, nil, nil
  if kind == "unit" or (kind == "digits" and startsStat[after]) then
    used, stat, n = NumberThenStat(k)
  elseif not kind and startsStat[token] then
    used, stat, n = StatThenNumber(k)
  end
  if not used then
    used, stat = 1, bareStats[token]
  end
  local last = k + used - 1
  if stat == nil or goods[tokens[last + 1]] then
    return nil
  end
  return last, stat, n
end

-- Whether an amount with its stat ends at tokens[k] ("65 sp for 2h").
function EnchantAsk.EndsAt(k)
  return amountEndingAt(k) ~= nil
end

-- Whether tokens[low..high] read as one thought: spaces, a hyphen, a "+" or a ":" between them.
local function isJoined(low, high)
  for k = low + 1, high do
    if BreakBefore(k, true) and not JoinedBefore(k) then
      return false
    end
  end
  return true
end

-- "1h" or "2h" when a hand word touches the "weapon" at tokens[k] ("2h weapon", "weapon 2h").
local function handBeside(k)
  local before, after = slotClass[tokens[k - 1]], slotClass[tokens[k + 1]]
  if (before == "1h" or before == "2h") and not weaponNouns[tokens[k - 1]] and not BreakBefore(k, true) then
    return before
  elseif (after == "1h" or after == "2h") and not weaponNouns[tokens[k + 1]] and not BreakBefore(k + 1, true) then
    return after
  end
  return k > 2 and not BreakBefore(k, true) and HandPair(k - 2) or HandPair(k + 1)
end

local owners, enchantingWords = set("my the"), set("enchant enchants enchantment enchantments ench")

-- Whether the "back" at tokens[k] is the cloak: "+5 agi to back", "5 agi enchant on my back", not "5 agi on, back
-- soon", "back in 5" or "60 armor back".
local function isCloak(k)
  local link = owners[tokens[k - 1]] and not BreakBefore(k) and k - 1 or k
  link = link - 1
  if not backLinks[tokens[link]] or tokens[k + 1] == "in" or BreakBefore(link + 1) or BreakBefore(link) then
    return false
  end
  local last = link - 1
  if enchantingWords[tokens[last]] and not BreakBefore(last) then
    last = last - 1
  end
  local _, _, n = amountEndingAt(last)
  return n ~= nil
end

-- The slot class named at tokens[k] and its last token; or nil. The other everyday slot words (hand, head)
-- are none: Words.slotClass leaves them out.
local function slotAt(k)
  local token = tokens[k]
  if token == "back" then
    return isCloak(k) and "cloak" or nil, k
  end
  local class = slotClass[token]
  if class == nil then
    class = handSide[token] and HandPair(k)
    return class or nil, k + 1
  elseif class == "weapon" then
    return handBeside(k) or class, k
  end
  return not weaponNouns[token] and class or nil, k
end

-- "LF armor to shield", "armor shield", "shield armor": an "armor" without an amount is a stat only beside a
-- shield, or with a linking word before a cloak. "Armor cloak" and "cloth armor to cloak" are gear. The callers
-- look the word at tokens[k] up in armorWords first, as most lines have none there.
local armorWords, armorKinds = set("armor armour"), set("plate mail chain leather cloth silk")
-- Next to "armor shield" these make it a list of gear: no enchant goes on them ("armor shield helm"). A weapon may
-- be where the next enchant goes ("shield armor sword crusader"), and "plate" may be what the wearer has on.
local gearBeside = set("spike spikes gear helm helmet legs pants belt shoulders")

-- Whether such a word touches tokens[first..last], an "armor" and its shield with nothing between.
local function isGearList(first, last)
  return (gearBeside[tokens[first - 1]] and not BreakBefore(first)) or (gearBeside[tokens[last + 1]] and not BreakBefore(last + 1)) or false
end

local function isArmorBefore(k, slotFirst)
  local class, isLinked = slotClass[tokens[slotFirst]], k < slotFirst - 1
  return not armorKinds[tokens[k - 1]] and ((class == "shield" and (isLinked or not isGearList(k, slotFirst))) or (class == "cloak" and isLinked))
end

local function isArmorBehind(k, slotLast)
  return k == slotLast + 1 and slotClass[tokens[slotLast]] == "shield" and not goods[tokens[k + 1]] and not isGearList(slotLast, k)
end

-- Where the last askFor stopped before and behind its slot: the first words that are none of reach.
local stopBefore, stopBehind = 0, 0

-- The ask for the slot at tokens[first..last]: the amount before it, else the one after it.
-- → first token, last token, stat, amount or nil, whether it stands after the slot; or nil.
local function askFor(first, last)
  local k = first - 1
  while reach[tokens[k]] do
    k = k - 1
  end
  stopBefore, stopBehind = k, 0
  local from, stat, n = amountEndingAt(k)
  if from and levelWords[tokens[from - 1]] and isJoined(from - 1, from) then
    return nil
  elseif from and isJoined(k, first) then
    return from, k, stat, n, false
  elseif armorWords[tokens[k]] and isArmorBefore(k, first) and isJoined(k, first) then
    return k, k, "armor", nil, false
  end
  k = last + 1
  while reach[tokens[k]] do
    k = k + 1
  end
  stopBehind = k
  local to
  to, stat, n = amountStartingAt(k)
  if to and isJoined(last, k) then
    return k, to, stat, n, true
  elseif armorWords[tokens[k]] and isArmorBehind(k, last) and isJoined(last, k) then
    return k, k, "armor", nil, true
  end
  return nil
end

-- The ask for one school's damage on the slot at tokens[first..last], in the same form as askFor's. Right after
-- an askFor that found none: it goes on from where that one stopped, as most lines hold no school.
local function schoolAskFor(first, last)
  local k = stopBefore
  local at = damageWords[tokens[k]] and k - 1 or k
  local stat = schoolDamage[tokens[at]]
  local n = stat and tonumber(tokens[at - 1])
  if n and OpenBefore(at - 1) and not levelWords[tokens[at - 2]] and isJoined(at - 1, first) then
    return at - 1, k, stat, n, false
  end
  k = stopBehind
  stat = k > last and schoolDamage[tokens[k + 1]]
  n = stat and tonumber(tokens[k]) or nil
  if not n then
    return nil
  end
  local to = damageWords[tokens[k + 2]] and k + 2 or k + 1
  if OpenBefore(k) and not resistWords[tokens[to + 1]] and isJoined(last, to) then
    return k, to, stat, n, true
  end
  return nil
end

-- The recipe among bySlot (Given's [stat]) under key, an amount or "best", for a slot class. "Enchant
-- Weapon" goes on two-handers too; a one-hander takes nothing else.
local function recipeFor(bySlot, class, key)
  local own = bySlot[class == "1h" and "weapon" or class]
  local id = own and own[key]
  if id == nil and class == "2h" then
    own = bySlot.weapon
    id = own and own[key]
  end
  return id
end

-- The entries of the enchant asked for, or nil. key: see recipeFor.
local function entriesFor(index, stat, class, key)
  local lookup = index.cannot
  local bySlot = lookup and lookup.given[stat]
  if not bySlot or key == nil then
    return nil
  end
  local id = recipeFor(bySlot, class, key)
  if id == nil and class == "weapon" and key ~= "best" and not lookup.unread[stat] then
    id = recipeFor(bySlot, "2h", key) -- "65sp to my weapon": only a two-hander takes that much
  end
  local record = id and index.recipeRecords[id] -- nil: a recipe the index leaves out (unbound)
  return record and record.entries or nil
end

-- Whether a known enchant for a slot class may give more than the lookup says: its text is missing, or the
-- lookup is while somebody here enchants.
local function isBlind(index, class)
  local lookup = index.cannot
  if lookup == nil then
    return index.professionWords.enchanter ~= nil
  end
  local slots = offers[class]
  for n = 1, #slots do
    if lookup.blind[slots[n]] then
      return true
    end
  end
  return false
end

local function setAsk(first, last, slotFirst, slotLast)
  EnchantAsk.first, EnchantAsk.last = first, last
  EnchantAsk.slotFirst, EnchantAsk.slotLast = slotFirst, slotLast
end

-- The entries of a known enchant that gives exactly the amount asked for on the weapon kind at tokens[k], with
-- the ask set (setAsk), its stat and its slot class; or nil. A smith makes a "65 sp sword", so a linking word
-- must stand before the kind ("65 sp on staff"), or the line asks for Enchanting.
local function weaponKindAsk(index, k)
  local class = slotClass[tokens[k]]
  class = class == "blade" and "weapon" or class -- a sword, mace or axe is one- or two-handed
  local first, last, stat, n, isAfter = askFor(k, k)
  local entries = first and entriesFor(index, stat, class, n)
  if not entries then
    return nil
  end
  local isLinked = false
  for i = isAfter and k or last + 1, k - 1 do
    isLinked = isLinked or kindLinks[tokens[i]] == true
  end
  if not isLinked and not PhraseMatch.IsNamed(ENCHANTING) then
    return nil
  end
  setAsk(first, last, k, k)
  return entries, stat, class
end

-- The recipe slot an ask for a slot class means in slotsOf: every hand word is a "weapon" there.
local function slotName(class)
  return (class == "1h" or class == "2h") and "weapon" or class
end

-- Whether the word before the slot at tokens[k] leaves it a plain slot. Another word may make it an item
-- nobody here knows ("shadowy gloves 20 sp"), and so may an "and" with no slot before it ("shadoweave and gloves").
local function isPlainSlot(index, k)
  local before = tokens[k - 1]
  return before == nil
    or reach[before]
    or filler[before]
    or index.intentSet[before]
    or index.professionWords[before] ~= nil
    or slotClass[before] ~= nil
    or (before == "and" and slotClass[tokens[k - 2]] ~= nil)
    or BreakBefore(k)
end

-- Whether an ask that no known enchant gives exactly is still one for an enchant, not for gear.
local function isClear(index, class, stat, n, isAfter)
  if (n and n < MIN_AMOUNT) or gearWords[tokens[EnchantAsk.slotFirst]] then
    return false
  elseif Tokenizer.itemCount > 0 or Tokenizer.linkNameCount > 0 then
    return false
  elseif isAfter and not isPlainSlot(index, EnchantAsk.slotFirst) then
    return false
  end
  local slots = slotsOf[stat]
  return slots ~= nil and slots[slotName(class)] == true
end

local function noteTokens(first, last)
  local n = askTokenCount
  for k = first, last do
    n = n + 1
    askTokens[n] = k
  end
  askTokenCount = n
end

-- With an armor type right behind it ("gloves 20 sp cloth") the ask may be gear, so Hide leaves it.
local function noteAsk(index, stat, class)
  local behind = max(EnchantAsk.last, EnchantAsk.slotLast) + 1
  if index.armorTags[tokens[behind]] == "type" and not BreakBefore(behind) then
    gearFirst, gearLast = min(EnchantAsk.first, EnchantAsk.slotFirst), behind
    return
  end
  noteTokens(EnchantAsk.first, EnchantAsk.last)
  noteTokens(EnchantAsk.slotFirst, EnchantAsk.slotLast)
  local slots = slotsOf[stat] or NO_SLOTS -- none for one school's damage
  if askCount == 0 or askSlots[askCount] ~= slots then
    askCount = askCount + 1
    askSlots[askCount] = slots
  end
  isForWeapon = isForWeapon or slotName(class) == "weapon"
end

-- The enchant the line asks for by amount, stat and slot, with its tokens in EnchantAsk.first..slotLast.
-- → "exact" and the entries of the known enchant that gives the amount, or that has a stat asked for without
-- one ("mp5 bracer"); else "near" for the first clear ask with a known enchant of its stat and slot, and the
-- entries of the best one, or for the first clear ask and nil when nobody knows one; else nil. See isDoubtful for "near". An armor type
-- before the slot ("cloth bracer") keeps it gear.
function EnchantAsk.Find(index, count)
  if not index.readsAmounts then
    return nil
  end
  local line, words = tokens, slotWords
  local slots, isNear, best = 0, false, nil
  local nearFirst, nearLast, nearSlot, nearSlotLast
  local clearClass = nil -- the class isBlind was asked about last: a line of one slot repeated asks once
  askTokenCount, askCount, isForWeapon, gearFirst, gearLast = 0, 0, false, 0, 0
  EnchantAsk.isDoubtful = false
  for k = 1, count do
    local token = line[k]
    if words[token] then
      slots = slots + 1
      local class, slotLast = slotAt(k)
      local first, last, stat, n, isAfter = nil, nil, nil, nil, nil
      if class and index.armorTags[tokens[k - 1]] ~= "type" then
        first, last, stat, n, isAfter = askFor(k, slotLast)
        if not first then
          first, last, stat, n, isAfter = schoolAskFor(k, slotLast)
        end
      elseif class == nil and weaponNouns[token] then
        local entries
        entries, stat, class = weaponKindAsk(index, k)
        if entries then
          noteAsk(index, stat, class)
          return "exact", entries
        end
      end
      if first then
        setAsk(first, last, k, slotLast)
        local entries = entriesFor(index, stat, class, n)
        if entries then
          noteAsk(index, stat, class)
          return "exact", entries
        elseif isClear(index, class, stat, n, isAfter) then
          noteAsk(index, stat, class)
          entries = entriesFor(index, stat, class, "best")
          if entries and n == nil then
            return "exact", entries
          end
          if class ~= clearClass then
            clearClass = class
            EnchantAsk.isDoubtful = EnchantAsk.isDoubtful or isBlind(index, class)
          end
          if not isNear or (entries and not best) then
            isNear, best = true, entries
            nearFirst, nearLast, nearSlot, nearSlotLast = first, last, k, slotLast
          end
        end
      end
      if slots == MAX_SLOTS then
        break
      end
    end
  end
  if not isNear then
    return nil
  end
  setAsk(nearFirst, nearLast, nearSlot, nearSlotLast)
  return "near", best
end

-- Not lowercase, so no step knows the word, and as long, so token positions hold.
local function hide(k)
  local n, word = hiddenCount + 1, tokens[k]
  hiddenAt[n], hiddenWord[n], hiddenCount = k, word, n
  tokens[k] = upper(word)
end

-- Whether the stat of an ask has an enchant for the slot class: "LF 20 sp gloves and bracer" may ask for two.
local function isAskedFor(class)
  local slot = slotName(class)
  for n = 1, askCount do
    if askSlots[n][slot] then
      return true
    end
  end
  return false
end

-- Whether a stat right before or after the slot at tokens[first..last] has an enchant for it: "resist cloak",
-- "resist to my cloak", "cloak resist", not "resist, cloak" and not "healing cloak".
local function isEnchantSlot(class, first, last)
  local slot = slotName(class)
  local k = first - 1
  while reach[tokens[k]] do
    k = k - 1
  end
  local slots = slotsOfWord[tokens[k]]
  if slots and slots[slot] and isJoined(k, first) then
    return true
  end
  k = last + 1
  while reach[tokens[k]] do
    k = k + 1
  end
  slots = slotsOfWord[tokens[k]]
  return slots ~= nil and slots[slot] == true and isJoined(last, k)
end

-- Whether the bag at tokens[k] is the customer's own or their pay: "in my linen bag", "mats in bags", "my bags are
-- full", "bags full of mats", "bags of gold", "tip a bag", "pay with runecloth bags". Not "bags full mats": all the
-- mats for them. Matcher asks it for every line, Hide for a line with an ask.
local function isOwnBag(k)
  local after, isFull = tokens[k + 1], tokens[k + 1] == "full"
  if isFull and tokens[k + 2] == "of" and isJoined(k, k + 2) then
    return true
  elseif after == "of" and payFill[tokens[k + 2]] and isJoined(k, k + 2) then
    return true
  end
  local at = bagMaterials[tokens[k - 1]] and k - 2 or k - 1
  if tokens[at] == "my" then
    local isState = bagStates[after] and not (isFull and tokens[k + 2] == "mats") and not BreakBefore(k + 1)
    if isJoined(at, k) and (isState or (bagHolders[tokens[at - 1]] and not BreakBefore(at))) then
      return true
    end
  end
  at = (articles[tokens[at]] or tokens[at] == "my") and at - 1 or at
  if tokens[at] == "in" and keptThere[tokens[at - 1]] and isJoined(at - 1, k) then
    return true
  end
  at = tokens[at] == "with" and at - 1 or at
  return payWords[tokens[at]] ~= nil and isJoined(at, k) and not (crafterWords[after] and not BreakBefore(k + 1))
end
EnchantAsk.IsOwnBag = isOwnBag

-- Whether the piece or bag at tokens[k] is one the customer has: "for my robe", "on my cloth gloves", "mats
-- in bag", or, where an ask is for that slot, "on a robe". "Craft my robe" asks for one.
local function isOwnThing(tags, k)
  if bagWords[tokens[k]] and isOwnBag(k) then
    return true
  end
  local from = tags[tokens[k - 1]] == "type" and k - 2 or k - 1
  local before, isMine = tokens[from], false
  while before == "my" or articles[before] do
    isMine = isMine or before == "my"
    from = from - 1
    before = tokens[from]
  end
  isMine = isMine or (before == "in" and bagWords[tokens[k]] ~= nil)
  if not ownBefore[before] or not (isMine or (before == "on" and slotWords[tokens[k]] and isAskedFor(slotAt(k)))) then
    return false
  end
  return isJoined(from, k)
end

local listedCount = 0 -- the slots isListed read in the running Hide, up to MAX_SLOTS
-- The list isToMake read last in the running Hide: the token before it, and whether a make word stands there. Hide
-- goes backwards, so the other slots of that list need no second look.
local listEdge, isMadeList = 0, false
-- Whether the line of the running Hide holds a make or made word at all, which spares most lines isToMake.
local hasMaker = false
local makerWords = set("craft crafting make making sew sewing made crafted sewn tailored") -- makeWords and madeWords

local function findMaker(count)
  local line, words = tokens, makerWords
  for k = 1, count do
    if words[line[k]] then
      return true
    end
  end
  return false
end

-- Whether tokens[k] goes on in a list of slots: "and" or a slot, also one Hide took, whatever sign parts them.
local function isListWord(k)
  local token = tokens[k]
  return token ~= nil and (token == "and" or slotClass[token] ~= nil or slotClass[lower(token)] ~= nil)
end

-- Whether the slot at tokens[k] is a piece to be made: "cloak crafted", or a make word before the list it is on ("craft
-- gloves and cloak", "make me some gloves, my cloak").
local function isToMake(k)
  if madeWords[tokens[k + 1]] and not BreakBefore(k + 1) then
    return true
  end
  if k <= listEdge then
    local at = k - 1
    while isListWord(at) or (makeLinks[tokens[at]] and isJoined(at, at + 1)) do
      at = at - 1
    end
    listEdge, isMadeList = at, makeWords[tokens[at]] ~= nil and isJoined(at, at + 1)
  end
  return isMadeList
end

-- Whether the next slot of the list tokens[k] is on was hidden for an ask: "make gloves + boots and my weapon 30sp" is
-- one wish, so the make word before it speaks of the enchants. Hide goes backwards: the boots are hidden by then, and a
-- slot still in place there is gear.
local function leadsToAsk(k)
  k = k + 1
  while tokens[k] == "and" or tokens[k] == "my" or articles[tokens[k]] do
    k = k + 1
  end
  local after = tokens[k]
  if after == nil or slotClass[after] or handSide[after] then
    return false
  end
  return (slotClass[lower(after)] or handSide[lower(after)]) ~= nil
end

-- Whether the slot at tokens[k..last] is gear for its make word, no slot of an ask. The callers ask hasMaker first,
-- as a long list has many slots and most lines no make word.
local function isPiece(k, last)
  return isToMake(k) and not leadsToAsk(last)
end

-- Whether the slot at tokens[k] goes on a list of slots ("30sp weapon + gloves + cloak"): right behind "and" or
-- another slot. A hand word or "back" is none, and an armor type behind it or a make word (isPiece) makes it gear.
local function isListed(tags, k)
  if listedCount == MAX_SLOTS or not isListWord(k - 1) then
    return false
  end
  listedCount = listedCount + 1
  local after = tokens[k + 1]
  return not (after and tags[lower(after)] == "type" and not BreakBefore(k + 1)) and not (hasMaker and isPiece(k, k))
end

-- Whether the word at tokens[k] only says more about the asks: another slot they may be for, the kind of the
-- weapon ("30sp weapon, sword") or what the wearer has on ("for my plate alt"). "Plate helm" is gear.
-- Without hasLead only the last: any other word may be gear, and nobody else would get the line.
local function isDetail(tags, k, hasLead)
  local token = tokens[k]
  if tags[token] == "type" then
    return tags[tokens[k + 1]] ~= "slot"
  elseif not hasLead then
    return false
  elseif isForWeapon and weaponNouns[token] then
    return true
  end
  local class, last = nil, k
  if slotWords[token] and not gearWords[token] and tags[tokens[k - 1]] ~= "type" then
    class, last = slotAt(k)
  end
  if class and isAskedFor(class) then
    return not (hasMaker and isPiece(k, last))
  elseif class and isListed(tags, k) then
    return true -- first, for a long list: the looks around the slot below cost more
  elseif (tags[token] == "slot" or bagWords[token]) and isOwnThing(tags, k) then
    return true
  end
  return class ~= nil and isEnchantSlot(class, k, last)
end

-- Takes the asks of the last Find out of the token buffer, with the words that say more about them, so the
-- steps for gear read only what else the line asks for ("LF 30sp weapon and bag"). Show puts them back.
-- hasLead: whether the enchanter gets the line when nothing else is left; without that, a word that may be
-- gear stays, so no line falls silent for it. So does each one before the last MAX_DETAILS: no request has more,
-- and this bounds the cost.
function EnchantAsk.Hide(index, count, hasLead)
  hiddenCount, listedCount, listEdge = 0, 0, count
  hasMaker = hasLead and findMaker(count)
  for n = 1, askTokenCount do
    hide(askTokens[n])
  end
  local tags = index.armorTags
  local line, slots, bags, nouns, details = tokens, slotWords, bagWords, weaponNouns, 0
  for k = count, 1, -1 do -- backwards: an armor type goes with the piece behind it ("on my cloth gloves")
    local token = line[k]
    -- The lookups spare a call for every other word of a long line.
    if (tags[token] or slots[token] or bags[token] or nouns[token]) and (k < gearFirst or k > gearLast) then
      details = details + 1
      if isDetail(tags, k, hasLead) then
        hide(k)
      end
      if details == MAX_DETAILS then
        break
      end
    end
  end
end

function EnchantAsk.Show()
  local line, places, words = tokens, hiddenAt, hiddenWord
  for n = hiddenCount, 1, -1 do -- backwards: a token two asks share was hidden twice
    line[places[n]] = words[n]
  end
  hiddenCount = 0
end

ns.EnchantAsk = EnchantAsk
return EnchantAsk
