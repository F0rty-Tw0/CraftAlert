local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")

-- What the "nobody here can make it" check (Forever) and its lookup build share: one spelling per
-- stat, the slot classes, the parts of an enchant name and the amounts in its effect text. Both
-- sides read the same tables, so a word means the same in a chat line and in a recipe name. Pure.
local CannotMakeWords = {}

local pairs, ipairs, type, tonumber = pairs, ipairs, type, tonumber
local lower, find, gsub, gmatch, match = string.lower, string.find, string.gsub, string.gmatch, string.match
local concat, max = table.concat, math.max

CannotMakeWords.ENCHANTING = 333 -- the profession key of Enchanting on Forever: its skill line

-- "a b c" -> { a = true, b = true, c = true }
function CannotMakeWords.Set(text)
  local out = {}
  for word in gmatch(text, "%S+") do
    out[word] = true
  end
  return out
end

-- The first word of an item that teaches a recipe: "Formula: Enchant Weapon - Crusader".
CannotMakeWords.recipeItem = CannotMakeWords.Set("recipe formula pattern plans schematic design manual")

-- Slot word of a chat line -> slot class. Everyday words (back, hand, ring, head, hood, vest,
-- hands, feet) are left out on purpose: they stay unexplained, and an unexplained word keeps the alert.
local slotClass = {
  ["1h"] = "1h",
  onehand = "1h",
  mainhand = "1h",
  mh = "1h",
  offhand = "offhand",
  oh = "offhand",
  ["2h"] = "2h",
  twohand = "2h",
  weapon = "weapon",
  weap = "weapon",
  wep = "weapon",
}
for class, list in pairs({
  chest = "chest robe chestpiece",
  bracer = "bracer bracers wrist wrists",
  cloak = "cloak cloaks cape",
  boots = "boots boot shoes",
  gloves = "gloves glove gauntlets",
  shield = "shield",
  necklace = "neck necklace amulet",
  blade = "sword mace axe",
  ["1h"] = "dagger daggers",
  ["2h"] = "staff polearm",
}) do
  for word in pairs(CannotMakeWords.Set(list)) do
    slotClass[word] = class
  end
end
-- "1 hand", "two handed", "main hand", "off hander": a side word, then a hand word.
local handSide = { ["1"] = "1h", one = "1h", main = "1h", ["2"] = "2h", two = "2h", off = "offhand" }
local handWord = CannotMakeWords.Set("h hand hander handed")
-- wants: class -> the recipe slots a line of that class can ask for ("Enchant Weapon" goes on a
-- two-hander as well). A plain "weapon" means a one-hander wherever an "Enchant Weapon" recipe fits the
-- request, and only else a two-hander: CannotMakeAnswers.SettleWeapon. A "blade" (sword, mace, axe) can
-- be either. offers: class -> the slots whose known enchants answer it. Where offers is
-- wider, a known enchant on the other slot keeps the alert (an off-hand can be a shield or a weapon).
local wants = { weapon = { "weapon", "2h" }, blade = { "weapon", "2h" }, ["2h"] = { "weapon", "2h" }, ["1h"] = { "weapon" }, offhand = { "offhand" } }
local offers = { offhand = { "offhand", "shield", "weapon" }, shield = { "shield", "offhand" } }
local CLASSES = { "chest", "bracer", "cloak", "boots", "gloves", "shield", "necklace", "weapon", "blade", "1h", "2h", "offhand" }
for _, class in ipairs(CLASSES) do
  wants[class] = wants[class] or { class }
  offers[class] = offers[class] or wants[class]
end

-- One spelling per stat, for chat words and recipe names alike.
local canon = {
  stam = "stamina",
  sta = "stamina",
  int = "intellect",
  agi = "agility",
  agil = "agility",
  str = "strength",
  spi = "spirit",
  def = "defense",
  defence = "defense",
  armour = "armor",
  sp = "spell power",
  spellpower = "spell power",
  spelldamage = "spell power",
  heal = "healing",
  deflect = "deflection",
  advance = "advanced",
  lifesteal = "lifestealing",
  crit = "critical strike",
}
-- Stat words in that spelling -> the family of EachLoose, EachStrict and the lookup's amounts.
local family = {
  stamina = "stamina",
  intellect = "intellect",
  agility = "agility",
  strength = "strength",
  spirit = "spirit",
  defense = "defense",
  armor = "armor",
  stats = "stats",
  healing = "healing",
  ["spell power"] = "sp",
  herbalism = "herbalism",
  skinning = "skinning",
  mining = "mining",
  -- Read in chat lines only (EnchantAsk): no effect text is searched for these, so they never silence.
  mana = "mana",
  mp = "mana",
  health = "health",
  hp = "health",
  mp5 = "mp5",
}
-- The first word of "fire res" -> its family, read in chat lines only as well.
local schools = {
  fire = "fire resistance",
  nature = "nature resistance",
  frost = "frost resistance",
  shadow = "shadow resistance",
  arcane = "arcane resistance",
}
-- Family asked for -> the families of a known enchant that answer it. Wider than the stat itself:
-- "sp" may mean spirit, "healing" may mean spell power, and "all stats" gives each single one. Healing
-- answers no request for spell power (the user's rule, 2026-12-27): EachLoose reads the spell damage
-- of a healing text.
local near = {
  sp = { "sp", "spirit" },
  healing = { "healing", "sp" },
  armor = { "armor", "defense" },
  defense = { "defense", "armor" },
  stats = { "stats" },
}
for _, stat in ipairs({ "stamina", "intellect", "agility", "strength", "spirit" }) do
  near[stat] = { stat, "stats" }
end
near.herbalism, near.skinning, near.mining = { "herbalism" }, { "skinning" }, { "mining" }

-- Rank words of enchant names, weakest first. A name without one ("Agility") ranks as BASE_TIER.
local TIERS = { inferior = 0, minor = 1, lesser = 2, greater = 4, advanced = 4, superior = 5, major = 6, excellent = 6, grand = 6, mighty = 7 }
local BASE_TIER = 3
-- Words of a name that do not tell what it gives: "Spell Power" is about "spell".
local generic = CannotMakeWords.Set("power weapon of the skill s")

-- "Greater Agi" -> "greater agility": lowercase, the Tokenizer's words, one spelling per stat.
function CannotMakeWords.Normalize(name)
  local words = {}
  for word in gmatch(lower(name), Tokenizer.WORD) do
    words[#words + 1] = canon[word] or word
  end
  return concat(words, " ")
end

-- Slot in an enchant name -> recipe slot (the values of wants and offers).
local slotNames = {
  chest = "chest",
  bracer = "bracer",
  cloak = "cloak",
  boots = "boots",
  gloves = "gloves",
  shield = "shield",
  ["off-hand"] = "offhand",
  necklace = "necklace",
  weapon = "weapon",
  ["2h weapon"] = "2h",
}

-- "Enchant Bracer - Greater Agility" -> "bracer", "greater agility"; nil for other names.
function CannotMakeWords.EnchantParts(name)
  local _, _, slot, suffix = find(lower(name), "^enchant (.-) %- (.+)$")
  if slot == nil then
    return nil
  end
  return slotNames[slot] or slot, CannotMakeWords.Normalize(suffix)
end

-- → the highest rank tier of a suffix, or nil, and its content words.
function CannotMakeWords.RankOf(suffix)
  local tier, core = nil, {}
  for word in gmatch(suffix, "%S+") do
    local t = TIERS[word]
    if t then
      tier = (tier == nil or t > tier) and t or tier
    elseif not generic[word] then
      core[#core + 1] = word
    end
  end
  return tier, core
end

-- { family, words of an effect text that name it }
local STAT_TEXT = {
  { "sp", "damage to spells" },
  { "sp", "spell power" },
  { "sp", "spell damage" },
  { "sp", "damage and healing" },
  { "sp", "damage spells" },
  { "healing", "healing" },
  { "stamina", "stamina" },
  { "intellect", "intellect" },
  { "agility", "agility" },
  { "strength", "strength" },
  { "spirit", "spirit" },
  { "stats", "all stats" },
  { "armor", "armor" },
  { "defense", "defense" },
  { "herbalism", "herbalism" },
  { "skinning", "skinning" },
  { "mining", "mining" },
}

local durations = CannotMakeWords.Set("sec second seconds min minute minutes hour hours")

-- Percentages and durations are never an amount asked for; "chest armor" is no armor; "1,000" is
-- one number, else a known enchant would seem to give less than it does.
local function clean(text)
  text = gsub(lower(text), "chest armor", "chest")
  text = gsub(text, "(%d),(%d%d%d)", "%1%2")
  text = gsub(text, "%d+%.?%d*%%", " ")
  return (gsub(text, "%d+%.?%d* ?(%a+)", function(unit)
    return durations[unit] and " " or nil
  end))
end

-- "a by 5, b and c by 6" -> an iterator over "a by 5", " b", "c by 6".
local function clausesOf(text)
  return gmatch(gsub(gsub(text, " and ", "\n"), ",", "\n"), "[^\n]+")
end

-- → whether it speaks of healing, and whether of damage. "healing spells" are no damage; any other
-- mention of spells or magic counts as damage.
local function healsAndHarms(text)
  local rest = gsub(text, "healing spell", "healing")
  local harms = find(rest, "damage", 1, true) or find(rest, "spell", 1, true) or find(rest, "magic", 1, true)
  return find(text, "healing", 1, true) ~= nil, harms ~= nil
end

-- The healing and the spell damage of a clean text that speaks of healing: each part of it must hold
-- one number for one of the two. → healing, damage (0: none); or nil when they cannot be told apart
-- safely, also for "damage and healing by up to 55", whose number is both.
local function splitHealing(text)
  local healing, damage = 0, 0
  for clause in clausesOf(text) do
    local _, count = gsub(clause, "%d+", "")
    local heals, harms = healsAndHarms(clause)
    if count > 0 or heals or harms then
      if count ~= 1 or heals == harms then
        return nil
      end
      local n = tonumber((match(clause, "%d+")))
      healing, damage = max(healing, heals and n or 0), max(damage, harms and n or 0)
    end
  end
  return healing, damage
end

-- Generous, for known enchants, whose amounts keep an alert: every number with every stat of the
-- text. Only healing and spell damage are told apart, where that is safe; else each number of a
-- healing text counts as spell damage too. fn(family, amount) must not yield.
function CannotMakeWords.EachLoose(text, fn)
  text = clean(text)
  local heals = find(text, "healing", 1, true) ~= nil
  local healing, damage = nil, nil
  if heals then
    healing, damage = splitHealing(text)
  end
  if healing then
    fn("healing", healing)
    if damage > 0 then
      fn("sp", damage)
    end
  end
  for n in gmatch(text, "%d+") do
    for _, stat in ipairs(STAT_TEXT) do
      local isSplit = healing and (stat[1] == "healing" or stat[1] == "sp")
      if not isSplit and find(text, stat[2], 1, true) then
        fn(stat[1], tonumber(n))
      end
    end
    if heals and not healing then
      fn("sp", tonumber(n))
    end
  end
end

-- Strict, for enchants nobody knows, whose amounts silence: only a clause with exactly one number and
-- one stat counts. "Damage and healing by up to 55" is one clause ("spell power*") that gives 55 of
-- both. fn(family, amount) must not yield.
function CannotMakeWords.EachStrict(text, fn)
  text = gsub(clean(text), "damage and healing", "spell power*")
  for clause in clausesOf(text) do
    local _, count = gsub(clause, "%d+", "")
    local stat, several = nil, false
    for _, pair in ipairs(STAT_TEXT) do
      if find(clause, pair[2], 1, true) then
        several = several or (stat ~= nil and stat ~= pair[1])
        stat = pair[1]
      end
    end
    if count == 1 and stat and not several then
      local n = tonumber((match(clause, "%d+")))
      fn(stat, n)
      if find(clause, "spell power*", 1, true) then
        fn("healing", n)
      end
    end
  end
end

-- Every percentage of an effect text. fn(percentage) must not yield.
function CannotMakeWords.EachPercent(text, fn)
  for n in gmatch(gsub(text, "(%d),(%d%d%d)", "%1%2"), "(%d*%.?%d+)%%") do
    fn(tonumber(n))
  end
end

-- Whether an effect text is complete. While the game still loads it, it is nil or empty, has an
-- unfilled variable ("$s1") or an amount of zero.
function CannotMakeWords.IsLoaded(text)
  if type(text) ~= "string" or text == "" or find(text, "$", 1, true) then
    return false
  end
  return not find(text .. " ", "%f[%d%.]0%.?[^%d%.]") -- "by 0" and "by 0.", not "0.5" or "1,000"
end

CannotMakeWords.slotClass, CannotMakeWords.handSide, CannotMakeWords.handWord = slotClass, handSide, handWord
CannotMakeWords.wants, CannotMakeWords.offers, CannotMakeWords.CLASSES = wants, offers, CLASSES
CannotMakeWords.canon, CannotMakeWords.family, CannotMakeWords.near = canon, family, near
CannotMakeWords.schools = schools
CannotMakeWords.BASE_TIER = BASE_TIER

ns.CannotMakeWords = CannotMakeWords
return CannotMakeWords
