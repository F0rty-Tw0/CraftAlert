local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

-- Static facts. The per-flavor rows mirror docs/knowledge/flavor-choices.md; rows marked
-- "inferred" there (Era, Wrath, Cata, MoP) copy TBC Anniversary until a client is probed.
local Constants = {}

Constants.version = "v1.0.10"

-- Sound kits valid on every probed flavor; 888 is invalid on Retail, so it is not shipped.
local SOUND_KITS = { 8959, 3081, 5274, 12867, 8960 }

local LEARN_BY_EVENT = 2 -- NEW_RECIPE_LEARNED (Retail, Forever: recipe ID)
local LEARN_BY_SYSTEM_MESSAGE = 1 -- CHAT_MSG_SYSTEM matched against ERR_LEARN_RECIPE_S (Classic)

local function channels(trade, services, general, lfg, guild, communities, yell)
  return { trade = trade, services = services, general = general, lfg = lfg, guild = guild, communities = communities, yell = yell }
end

local function classicFlavor(craftFrame)
  return {
    learnSignal = LEARN_BY_SYSTEM_MESSAGE,
    learnPatternGlobal = "ERR_LEARN_RECIPE_S",
    linkInLearnText = false,
    channels = channels(true, false, true, false, true, false, true),
    soundKits = SOUND_KITS,
    craftFrame = craftFrame,
  }
end

-- Channels (zone channel IDs General 1, Trade 2, Services 42) as observed in Phase 0.
-- Retail Services was not observed but the channel exists there; Communities is Retail and Forever only.
Constants.flavors = {
  retail = {
    learnSignal = LEARN_BY_EVENT,
    learnPatternGlobal = nil,
    linkInLearnText = false,
    channels = channels(true, true, true, true, true, true, true),
    soundKits = SOUND_KITS,
    craftFrame = false,
  },
  forever = {
    learnSignal = LEARN_BY_EVENT,
    learnPatternGlobal = nil,
    linkInLearnText = false,
    channels = channels(true, true, true, false, true, true, true),
    soundKits = SOUND_KITS,
    craftFrame = false,
  },
  era = classicFlavor(true),
  tbc = classicFlavor(true),
  wrath = classicFlavor(false),
  cata = classicFlavor(false),
  mop = classicFlavor(false),
}

-- §6.3: defaults for the editable intent and blocker lists.
Constants.intentWords = { "lf", "lfc", "lfrc", "wtb", "wtc", "need", "needs", "looking", "any", "any1", "anyone", "who", "recraft" }
Constants.blockerWords = { "wts", "lfw", "selling" }

-- §6.2 item 2: filler and tier words. An alias made only of these (or of slang, stat,
-- profession, intent and blocker words) is never created, so "enchant weapon" is no alias.
Constants.aliasStopWords = {
  "enchant",
  "of",
  "the",
  "and",
  "recipe",
  "pattern",
  "plans",
  "formula",
  "schematic",
  "minor",
  "lesser",
  "greater",
  "superior",
  "major",
}

-- §6.4: slot words that count only next to another slot/type word, a phrase or a crafting cue
-- word: body parts, "ring" ("ring me when ready", "ring of blood"; user ruling 2026-10-20)
-- and "back" ("be back in 5", "pay you back"; user ruling 2026-10-21). "hand", "band", "hood" and
-- "vest" ("need a hand", "band together") join them (user ruling 2026-10-24).
Constants.ambiguousWords = { "legs", "leg", "head", "hands", "feet", "ring", "back", "hand", "band", "hood", "vest" }

-- Words only a buyer writes: "/w me" beside one is no ad (Matcher), and one directly before an
-- ambiguous armor slot word counts it when the sender's class is known (WordGroups; user ruling
-- 2026-10-24). Fixed, not the editable intent list.
Constants.buyerWords = { lf = true, lfc = true, lfrc = true, wtb = true, wtc = true }

-- Class-armor spec §5: words that mark a line as asking for crafting, so an ambiguous slot word
-- counts (§6.4) and may take the sender's armor type. Every profession word counts too. Fixed,
-- not user-editable.
Constants.craftCueWords = { "crafter", "craft", "crafted", "maker", "recraft", "recrafter", "recrafting" }

-- §6.4: words skipped between a cue word and the ambiguous word it partners, which must
-- otherwise be next to each other ("LF crafter for my legs"; user ruling 2026-10-21).
Constants.cueFillerWords = { "for", "a", "my", "the", "some", "me" }

-- §7.4: greeting templates. Only Retail has crafting orders to point an alt's customer to.
-- Spec §10 C3: the other flavors end each one in {city}, which is empty outside a capital.
local function templates(altItemTail, cityTail)
  return {
    item = "Hi! I can craft {item}." .. cityTail,
    altItem = "Hi! My alt {crafter} can craft {item}, " .. altItemTail .. cityTail,
    profession = "Hi! I have {profession}, what do you need?" .. cityTail,
    altProfession = "Hi! My alt {crafter} has {profession}, what do you need?" .. cityTail,
  }
end

local CITY_TAIL = " {city}"

Constants.templates = {
  retail = templates("send the order there.", ""),
  forever = templates("whisper them.", CITY_TAIL),
  era = templates("whisper them.", CITY_TAIL),
  tbc = templates("whisper them.", CITY_TAIL),
  wrath = templates("whisper them.", CITY_TAIL),
  cata = templates("whisper them.", CITY_TAIL),
  mop = templates("whisper them.", CITY_TAIL),
}

ns.Constants = Constants
return Constants
