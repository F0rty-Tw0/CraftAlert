local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Known = ns.CannotMakeKnown or require("CraftAlert.Model.CannotMakeKnown")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")

-- For the build of CannotMakeLookup only: compares one recipe that nobody can make with what is
-- known, and writes the answers for an enchant: by name, by amount and per slot class. An answer is
-- true (nobody can make it) or false; false and absent keep the alert.
-- `book` is that of CannotMakeKnown.Read with two fields more: offered (CannotMakeKnown.Offered) and
-- withWord (KnownByWord below).
local CannotMakeAnswers = {}

local ipairs, type = ipairs, type
local find, gmatch, match = string.find, string.gmatch, string.match
local offers, near = Words.offers, Words.near

local ENCHANTING = Words.ENCHANTING

-- Recipe slot -> the slot classes of a line that can ask for it: Words.wants, turned around.
local classesOf = {}
for _, class in ipairs(Words.CLASSES) do
  for _, slot in ipairs(Words.wants[class]) do
    classesOf[slot] = classesOf[slot] or {}
    classesOf[slot][#classesOf[slot] + 1] = class
  end
end

-- The answers of map[key], made on first use. A recipe of another profession with the same name
-- (a number) gives way.
local function wantOf(map, key)
  local want = map[key]
  if type(want) ~= "table" then
    want = { prof = ENCHANTING }
    map[key] = want
  end
  return want
end

-- false wins over true: another enchant of the same words may be out of reach where this one is not.
local function answer(want, class, cannot)
  if want[class] == nil or not cannot then
    want[class] = cannot
  end
end

-- "weapon" takes the answer of "1h" when that has one, so an enchant that goes on two-handers only does
-- not count: "30 sp to weapon" with only a +30 for two-handers known is silent (the user's rule, 2026-12-28). Without one ("weapon impact") only two-handers have it, and the answer stays.
function CannotMakeAnswers.SettleWeapon(want)
  if want["1h"] ~= nil then
    want.weapon = want["1h"]
  end
end

-- → the amounts and the percentages of an effect text; none while it loads.
local function readText(text)
  local amounts, percents = {}, {}
  if Words.IsLoaded(text) then
    Words.EachStrict(text, function(stat, n)
      amounts[#amounts + 1] = { stat = stat, n = n }
    end)
    Words.EachPercent(text, function(n)
      percents[#percents + 1] = n
    end)
  end
  return amounts, percents
end

-- Whether an enchant is asked for its spell power: its name says so and its text gives an amount.
local function isForSpellPower(suffix, amounts)
  for _, amount in ipairs(amounts) do
    if amount.stat == "sp" then
      return find(suffix, "spell power", 1, true) ~= nil
    end
  end
  return false
end

-- Whether a known enchant in one of slots answers the enchant asked for by name: the same stat at
-- exactly the rank tier (nil: any), or the same amount under another name. While a text is missing the
-- amounts cannot be compared, so any rank counts. A name of rank words only says nothing, so it counts
-- as met. Healing never answers a request for spell power, also where the enchant asked for gives both.
local function isMet(offered, enchant, slots, tier)
  if not enchant.loaded or Known.IsBlind(offered, slots) then
    tier = nil
  end
  if #enchant.core == 0 or Known.NameMet(offered, slots, tier, enchant.core) then
    return true
  end
  for _, amount in ipairs(enchant.amounts) do
    local counts = amount.stat ~= "healing" or not enchant.forSpellPower
    if counts and Known.Gives(offered, slots, amount.stat, amount.n) then
      return true
    end
  end
  return false
end

-- Word -> the known recipes whose name holds it, for MayBeShort.
function CannotMakeAnswers.KnownByWord(known, pause)
  local withWord = {}
  for _, row in ipairs(known) do
    row.padded = " " .. row.phrase .. " "
    for word in gmatch(row.phrase, "%S+") do
      withWord[word] = withWord[word] or {}
      withWord[word][#withWord[word] + 1] = row
    end
    pause()
  end
  return withWord
end

-- "Flame Gown" may be short for a known "Filigreed Flame Gown": all its words, together, in order.
-- The name of an enchant ("insight") is held against the other Enchanting recipes only ("Orb of
-- Mystic Insight"): isMet compares it with the known enchants, slot by slot.
function CannotMakeAnswers.MayBeShort(withWord, phrase, isEnchant)
  local padded = " " .. phrase .. " "
  for _, row in ipairs(withWord[match(phrase, "%S+$")] or {}) do
    if find(row.padded, padded, 1, true) then
      if not isEnchant or (row.prof == ENCHANTING and Words.EnchantParts(row.name) == nil) then
        return true
      end
    end
  end
  return false
end

-- The percentages a line may name beside this name ("1% shield crit"), per slot class: another slot's
-- enchant of the same name can have another one.
local function addPercents(want, enchant)
  for _, n in ipairs(enchant.percents) do
    want.percents = want.percents or {}
    local classes = want.percents[n] or { any = true }
    want.percents[n] = classes
    for _, class in ipairs(classesOf[enchant.slot] or {}) do
      classes[class] = true
    end
  end
end

-- The one-word name customers use, or nil: "fiery" for "fiery weapon", "riding" for "riding skill".
local function shortName(suffix)
  return match(suffix, "^(%S+) weapon$") or match(suffix, "^(riding) skill$")
end

-- Whether a name says what the enchant gives in a word customers also use for one of another name:
-- "superior def bracer" is Deflection, "threat cloak" Subtlety, "speed gloves" Haste. Words.RankOf leaves
-- only "spell" of "spell power".
local saysStat = { spell = true, threat = true, speed = true }

local function isStatName(core)
  for _, word in ipairs(core) do
    if Words.family[word] or saysStat[word] then
      return true
    end
  end
  return false
end

-- want.from: "name" for a name that means this enchant only, so a slot it has no version for belongs to
-- another want ("crusader +10 stam on chest"). In "+9 str and superior def to bracer" it may not.
local function addName(phrases, book, enchant)
  local offered = book.offered
  if not enchant.muted and CannotMakeAnswers.MayBeShort(book.withWord, enchant.suffix, true) then
    return
  end
  local want = wantOf(phrases, enchant.suffix)
  want.from = not isStatName(enchant.core) and "name" or nil
  addPercents(want, enchant)
  local short = shortName(enchant.suffix)
  if short and phrases[short] == nil and not CannotMakeAnswers.MayBeShort(book.withWord, short, true) then
    phrases[short] = want
  end
  for _, class in ipairs(classesOf[enchant.slot] or {}) do
    answer(want, class, not isMet(offered, enchant, offers[class], enchant.tier))
  end
  -- No slot named: a known one on any slot may be meant, compared by rank word only.
  answer(want, "any", #enchant.core > 0 and not Known.NameMet(offered, offered.slots, enchant.tier, enchant.core))
end

-- No slot named: a known enchant of exactly this amount on any slot may be meant, and so may one
-- whose text is missing.
local function mayBeExact(offered, amount)
  if offered.blind.any then
    return true
  end
  for _, stat in ipairs(near[amount.stat]) do
    if offered.exact[stat] and offered.exact[stat][amount.n] then
      return true
    end
  end
  return false
end

local function addAmounts(amounts, offered, enchant)
  for _, amount in ipairs(enchant.amounts) do
    local stat, n = amount.stat, amount.n
    amounts[stat] = amounts[stat] or {}
    local want = wantOf(amounts[stat], n)
    for _, class in ipairs(classesOf[enchant.slot] or {}) do
      answer(want, class, not Known.AmountMet(offered, offers[class], stat, n))
    end
    answer(want, "any", not mayBeExact(offered, amount))
  end
end

-- → whether a link to it can be refused. A link names its slot, so it is judged like the name with
-- that slot: "Enchant Weapon" as a one-hander (SettleWeapon). It also names its rank: "Agility" is the
-- base rank there, where the typed word may mean any.
function CannotMakeAnswers.AddEnchant(out, book, row, text)
  local slot, suffix = Words.EnchantParts(row.name)
  local tier, core = Words.RankOf(suffix)
  local enchant = { slot = slot, suffix = suffix, tier = tier, core = core, muted = row.muted }
  enchant.amounts, enchant.percents = readText(text)
  enchant.loaded = Words.IsLoaded(text)
  enchant.forSpellPower = isForSpellPower(suffix, enchant.amounts)
  addName(out.phrases, book, enchant)
  addAmounts(out.amounts, book.offered, enchant)
  return not isMet(book.offered, enchant, offers[slot == "weapon" and "1h" or slot] or { slot }, tier or Words.BASE_TIER)
end

ns.CannotMakeAnswers = CannotMakeAnswers
return CannotMakeAnswers
