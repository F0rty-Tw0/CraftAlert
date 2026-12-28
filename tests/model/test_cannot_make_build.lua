local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- CannotMakeLookup.Build (spec 2026-12-27-cannot-make 5.2, 6.3, 7.3) and the shared word helpers.
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR
local CRUSADER, SPELL_POWER, GREATER_AGILITY = 20034, 22749, 1248500
local SUPERIOR_AGILITY, RUNECLOTH_BAG, MOONCLOTH_BAG = 1248599, 18405, 18445
local DAY = 86400

-- change(crafter, db, ns) edits the book before the build. → the lookup, or an empty one for nil.
local function built(change, rows)
  local ns, db = Book.load(rows)
  if change then
    change(db.characters[Book.CRAFTER], db, ns)
  end
  local lookup = Book.lookup(ns, db)
  return lookup or { phrases = {}, amounts = {}, links = {}, starts = {} }, lookup
end

local function crusaderIsSilent(lookup)
  return lookup.links[CRUSADER] == ENCH and lookup.phrases.crusader ~= nil and lookup.phrases.crusader.any == true
end

local function testWords()
  local ns = Book.load()
  local Words = ns.CannotMakeWords
  Assert.equal(Words.Normalize("Greater Agi"), "greater agility")
  Assert.equal(Words.Normalize("Superior Crit"), "superior critical strike")
  Assert.same({ Words.EnchantParts("Enchant 2H Weapon - Mighty Spell Power") }, { "2h", "mighty spell power" })
  Assert.same({ Words.EnchantParts("Enchant Off-Hand - Excellent Spirit") }, { "offhand", "excellent spirit" })
  Assert.equal(Words.EnchantParts("Brilliant Wizard Oil"), nil)
  Assert.same({ Words.RankOf("greater agility") }, { 4, { "agility" } })
  Assert.same({ Words.RankOf("agility") }, { nil, { "agility" } })
  for _, text in ipairs({ "give 70 additional armor.", "by 10.", "by 0.5", "by 0.5.", "by 1.0 for", "give 1,000 armor" }) do
    Assert.equal(Words.IsLoaded(text), true, text)
  end
  for _, text in ipairs({ "", "give $s1 armor", "give 0 armor", "Increases stamina by 0.", "by 0 for 5 sec", "by 0" }) do
    Assert.falsy(Words.IsLoaded(text), text)
  end
  Assert.falsy(Words.IsLoaded(nil), "no text yet")
end

local function testBook()
  local lookup = built()
  Assert.truthy(crusaderIsSilent(lookup))
  Assert.equal(lookup.starts.crusader, 1)
  Assert.equal(lookup.phrases["mooncloth bag"], TAILOR)
  Assert.equal(lookup.links[MOONCLOTH_BAG], TAILOR)
  Assert.equal(lookup.starts.mooncloth, 2)
  Assert.equal(lookup.phrases["runecloth bag"], nil, "known")
  Assert.equal(lookup.phrases["flame gown"], nil, "may be short for the known Filigreed Flame Gown")
  local thirty = lookup.amounts.sp[30]
  Assert.same({ thirty.any, thirty["1h"], thirty.weapon, thirty["2h"] }, { true, true, true, true }, "+55 for two-handers is no +30")
end

-- The Greater Agility of the book gives what the known Superior Agility gives: one answers the other.
local function equalAgility(db)
  local texts = db.catalog[ENCH].texts
  texts[GREATER_AGILITY] = texts[SUPERIOR_AGILITY]
end

-- Spec 11 point 8: a linked enchant asks for its slot and its rank or amount; a stronger one is no answer.
local function testLinkedEnchant()
  local lookup = built(function(_, db)
    equalAgility(db)
  end)
  Assert.equal(lookup.links[GREATER_AGILITY], nil, "Bracer - Superior Agility gives the same")
  lookup = built()
  Assert.equal(lookup.links[GREATER_AGILITY], ENCH)
  Assert.equal(lookup.links[SPELL_POWER], ENCH, "the known +55 is for two-handers only")
end

-- No link is refused here, only "superior spirit" without a slot (compared by rank alone): the lookup must not be dropped as empty.
local function testLookupWithoutLinks()
  local _, lookup = built(nil, {
    { 1, ENCH, "Enchant Off-Hand - Superior Spirit", "Permanently enchant it to add 9 to spirit.", false },
    { 2, ENCH, "Enchant Shield - Radiance", "Permanently enchant it to add 9 to spirit.", true },
  })
  Assert.truthy(lookup, "a lookup without links")
  Assert.equal(next(lookup.links), nil)
  Assert.equal(lookup.phrases["superior spirit"].any, true)
end

-- Spec 11 point 1: `learnt` is per character, and only enabled ones count.
local function testLearnt()
  Assert.falsy(crusaderIsSilent(built(function(crafter)
    crafter.learnt = { [CRUSADER] = true }
  end)))
  Assert.truthy(
    crusaderIsSilent(built(function(_, db)
      local other = Fixture.character({ ENCH }, {})
      other.enabled, other.learnt = false, { [CRUSADER] = true }
      db.characters.Other = other
    end)),
    "a disabled character"
  )
  local lookup = built(function(crafter)
    crafter.recipes[RUNECLOTH_BAG].muted = true
    crafter.learnt = { [RUNECLOTH_BAG] = true }
  end)
  Assert.equal(lookup.phrases["runecloth bag"], TAILOR, "stored muted: the mark no longer counts")
end

-- Spec 5.2: a learned recipe that neither the character nor a current list names may be of any of its
-- professions, and of no other character's.
local function testLearntWithoutName()
  local UNKNOWN = 5
  local lookup = built(function(crafter)
    crafter.learnt = { [UNKNOWN] = true }
  end)
  Assert.falsy(crusaderIsSilent(lookup))
  Assert.equal(lookup.phrases["mooncloth bag"], nil)
  for _, enabled in ipairs({ true, false }) do
    lookup = built(function(_, db)
      local other = Fixture.character({ ENCH }, {})
      other.enabled, other.learnt = enabled, { [UNKNOWN] = true }
      db.characters.Other = other
    end)
    Assert.equal(crusaderIsSilent(lookup), not enabled, "a second enchanter")
    Assert.equal(lookup.phrases["mooncloth bag"], TAILOR, "the second enchanter is no tailor")
  end
end

-- Spec 5.2: an empty name, stored by an older version, names nothing. It is in doubt only while no
-- current list has the ID and the player did not mute it.
local function testStoredWithoutName()
  local UNKNOWN = 5
  local cases = {
    -- { what, muted, learnt, listed, whether Enchanting and Tailoring stay silent }
    { "stored", false, false, false, false, true },
    { "stored muted", true, false, false, true, true },
    { "stored, listed", false, false, true, true, true },
    { "learned, may be of any profession", false, true, false, false, false },
    { "learned muted", true, true, false, true, true },
    { "learned, listed", false, true, true, true, true },
  }
  for _, case in ipairs(cases) do
    local what, muted, learnt, listed, enchanting, tailoring = unpack(case)
    local lookup = built(function(crafter, db)
      crafter.recipes[UNKNOWN] = { name = "", prof = ENCH, muted = muted or nil }
      crafter.learnt = learnt and { [UNKNOWN] = true } or nil
      db.catalog[ENCH].names[UNKNOWN] = listed and "Enchant Boots - Speed" or nil
    end)
    Assert.equal(crusaderIsSilent(lookup), enchanting, what)
    Assert.equal(lookup.phrases["mooncloth bag"], tailoring and TAILOR or nil, what)
    Assert.equal(lookup.links[UNKNOWN], nil, what)
  end
end

-- Spec 5.2: each doubt keeps every Enchanting request alerting and leaves Tailoring alone.
local function testDoubts()
  local function import(age, recipes)
    return function(_, db)
      local other = Fixture.character({ ENCH }, recipes or { [1] = { name = "Enchant Boots - Speed", prof = ENCH } })
      other.source, other.importedAt = "import", age and Book.NOW - age
      db.characters.Other = other
    end
  end
  local function second(edit)
    return function(_, db)
      db.characters.Other = Fixture.character({ ENCH }, {})
      edit(db.characters.Other)
    end
  end
  local cases = {
    {
      "window never opened",
      true,
      function(crafter)
        crafter.professions[ENCH].read = false
      end,
    },
    {
      "unsure",
      true,
      function(crafter)
        crafter.professions[ENCH].unsure = true
      end,
    },
    { "a second character never opened the window", true, second(function(other)
      other.professions[ENCH].read = nil
    end) },
    { "the same, disabled", false, second(function(other)
      other.professions[ENCH].read, other.enabled = nil, false
    end) },
    { "import without a date", true, import(nil) },
    { "import of 7 days", false, import(7 * DAY) },
    { "import older than 7 days", true, import(7 * DAY + 1) },
    { "import dated in the future", true, import(-1) },
    { "fresh import with no recipe of the profession", true, import(0, {}) },
  }
  for _, case in ipairs(cases) do
    local lookup = built(case[3])
    Assert.equal(not crusaderIsSilent(lookup), case[2], case[1])
    Assert.equal(lookup.phrases["mooncloth bag"], TAILOR, case[1])
  end
end

-- Only characters in scope count, as in the index.
local function testScope()
  local lookup = built(function(_, db, ns)
    db.characters.Far = Fixture.character({ ENCH }, { [CRUSADER] = { name = "Enchant Weapon - Crusader", prof = ENCH } })
    ns.RealmTag.InScope = function(_, key)
      return key ~= "Far"
    end
  end)
  Assert.truthy(crusaderIsSilent(lookup))
end

-- A finished walk stores a recipe and clears its marks between two steps of a running build.
local function testMarksSettleDuringBuild()
  for _, mark in ipairs({ "learnt", "unsure" }) do
    local at, steps = 0, 1
    while at < steps do
      at = at + 1
      local ns, db = Book.load()
      local crafter, step = db.characters[Book.CRAFTER], 0
      crafter.learnt = mark == "learnt" and { [CRUSADER] = true } or nil
      crafter.professions[ENCH].unsure = mark == "unsure" or nil
      local lookup = Book.lookup(ns, db, function()
        step = step + 1
        if step == at then
          crafter.recipes[CRUSADER] = { name = db.catalog[ENCH].names[CRUSADER], prof = ENCH }
          crafter.learnt, crafter.professions[ENCH].unsure = nil, nil
        end
      end)
      steps = step
      Assert.equal(lookup and lookup.links[CRUSADER], nil, mark .. " settled at step " .. at)
    end
  end
end

-- Spec 11 point 3: a read job may change `recipes` between two steps.
local function testRecipesChangeDuringBuild()
  local ns, db = Book.load()
  local recipes, changed = db.characters[Book.CRAFTER].recipes, false
  local lookup = Book.lookup(ns, db, function()
    if not changed then
      changed = true
      for id in pairs(recipes) do
        recipes[id] = nil
      end
      for id = 1, 500 do
        recipes[id] = { name = "Pattern " .. id, prof = TAILOR }
      end
    end
  end)
  Assert.truthy(changed and lookup, "the build ran to its end")
end

-- A row may leave the saved list between any two steps, also after its key was copied.
local function testListChangesDuringBuild()
  local ns, db = Book.load()
  local names, steps = db.catalog[ENCH].names, 0
  local name = names[CRUSADER]
  Book.lookup(ns, db, function()
    steps = steps + 1
  end)
  for at = 1, steps do
    names[CRUSADER] = name
    local step = 0
    local lookup = Book.lookup(ns, db, function()
      step = step + 1
      if step == at then
        names[CRUSADER] = nil
      end
    end)
    Assert.truthy(lookup, "removed at step " .. at)
  end
end

-- Spec 11 point 7: the list's name comes first; the stored one may be in another language.
local function testStoredNameInAnotherLanguage()
  local lookup = built(function(crafter, db)
    equalAgility(db)
    crafter.recipes[SUPERIOR_AGILITY].name = "Armschiene verzaubern - Überragende Beweglichkeit"
  end)
  Assert.equal(lookup.links[GREATER_AGILITY], nil)
end

-- Spec 8 and 11 point 10: a muted recipe is one nobody can make, but only with a current list.
local function testMuted()
  local function mute(edit)
    return function(crafter, db)
      crafter.recipes[RUNECLOTH_BAG].muted = true
      if edit then
        edit(db)
      end
    end
  end
  Assert.equal(built(mute()).phrases["runecloth bag"], TAILOR)
  Assert.equal(
    built(mute(function(db)
      db.catalog[TAILOR] = nil
    end)).phrases["runecloth bag"],
    nil,
    "no list"
  )
  Assert.equal(
    built(mute(function(db)
      db.catalog[TAILOR].build = "1"
    end)).phrases["runecloth bag"],
    nil,
    "a list of another build"
  )
  Assert.equal(
    built(mute(function(db)
      db.characters.Other = Fixture.character({ TAILOR }, { [RUNECLOTH_BAG] = { name = "Runecloth Bag", prof = TAILOR } })
    end)).phrases["runecloth bag"],
    nil,
    "known unmuted by another character"
  )
end

-- State "Loading": without the text of a known enchant names still work, and amounts without a slot
-- alert. The amounts on its own slot are a row of KNOWN_ANSWERS.
local function testMissingText()
  local lookup = built(function(_, db)
    db.catalog[ENCH].texts[1248607] = nil
  end)
  Assert.truthy(crusaderIsSilent(lookup))
  Assert.same({ lookup.amounts.sp[30].any, lookup.amounts.sp[30]["1h"] }, { false, true })
end

-- Amounts of effect texts: a duration is no amount, and "1,000" is one number.
local function testAmounts()
  local Words = Book.load().CannotMakeWords
  local function read(each, text)
    local out = {}
    each(text, function(stat, n)
      out[#out + 1] = stat .. " " .. n
    end)
    return out
  end
  Assert.same(read(Words.EachLoose, "give 1,000 armor"), { "armor 1000" })
  Assert.same(read(Words.EachStrict, "give 1,000 armor"), { "armor 1000" })
  for _, unit in ipairs({ "sec", "minute", "hours" }) do
    Assert.same(read(Words.EachStrict, "a burst of strength for 1 " .. unit), {}, unit)
  end
  Assert.same(read(Words.EachStrict, "add 10 agility and 5% stamina, 3 strength or spirit"), { "agility 10" })
  Assert.same(read(Words.EachStrict, "spell damage and healing by up to 6"), { "sp 6", "healing 6" })
  Assert.same(read(Words.EachStrict, "healing by up to 11 and spell damage by up to 4"), { "healing 11", "sp 4" })
end

-- Spec 7.3: what a known enchant gives in spell damage and in healing. Its healing answers no request
-- for spell damage, but a text whose amounts cannot be told apart counts every number for both.
local function testSpellDamageOfHealingTexts()
  local Words = Book.load().CannotMakeWords
  local function most(text)
    local best = {}
    Words.EachLoose(text, function(stat, n)
      best[stat] = math.max(best[stat] or 0, n)
    end)
    return best
  end
  for _, case in ipairs({
    -- spell damage, healing, effect text
    { 8, 24, "Increase the effects of your healing spells by up to 24 and the effects of your damage spells by up to 8." },
    { 12, 35, "Increase the caster's healing spells by up to 35 and damage spells by up to 12." },
    { 19, 55, "Add up to 55 points of healing to healing spells and up to 19 points of damage to damage spells." },
    { 30, 55, "Add up to 30 damage to spells and up to 55 points of healing to healing spells." },
    { 34, 100, "Increase healing by up to 100 and damage by up to 34." },
    { 4, 11, "Increase healing by up to 11 and spell damage by up to 4." },
    { 6, 6, "Increase spell damage and healing by up to 6." },
    { 55, 55, "Increase damage and healing by up to 55." },
    { nil, 24, "Increase healing spells by up to 24." },
    { 24, 24, "Increase healing and all other spells by up to 24." },
    -- not split safely
    { 24, 24, "Increase healing and damage by up to 24 and 8." },
    { 24, 24, "Increase healing by up to 24, or 8 for damage and healing spells." },
    { 24, 24, "Increase healing by up to 24. Damage by up to 8." },
    { 24, 24, "Increase healing by up to 24 and by up to 8." },
    { 24, 24, "Increase healing by up to 24, damage by up to 8 and the damage of fire spells." },
  }) do
    local best = most(case[3])
    Assert.same({ best.sp, best.healing }, { case[1], case[2] }, case[3])
  end
  Assert.equal(most("Increase healing by up to 24, damage by up to 8 and Stamina by 5.").stamina, 24, "other stats stay generous")
end

-- Spec 7.1: "insight" may be short for a known recipe that is no enchant.
local function testEnchantNameShortForOtherRecipe()
  local INSIGHT, ORB = 101, 102
  local function rows(orbKnown)
    return {
      { INSIGHT, ENCH, "Enchant Weapon - Insight", "Permanently enchant a Melee Weapon to grant Insight.", false },
      { ORB, ENCH, "Orb of Mystic Insight", false, orbKnown },
    }
  end
  Assert.equal(built(nil, rows(false)).phrases.insight.any, true, "nobody knows the orb")
  local lookup = built(nil, rows(true))
  Assert.equal(lookup.phrases.insight, nil)
  Assert.equal(lookup.links[INSIGHT], ENCH, "a link is no short name")
  lookup = built(function(crafter)
    crafter.recipes[INSIGHT] = { name = "Enchant Weapon - Insight", prof = ENCH, muted = true }
  end, rows(true))
  Assert.equal(lookup.phrases.insight.any, true, "the full name of a muted recipe")
end

-- "Any slot" means every slot a known enchant has, also one no chat word names.
local function testKnownOnUnusualSlot()
  local lookup = built(nil, {
    { 101, ENCH, "Enchant Boots - Stamina", "Increase Stamina by 5.", false },
    { 102, ENCH, "Enchant Ring - Greater Stamina", "Increase Stamina by 9.", true },
  })
  Assert.same({ lookup.phrases.stamina.any, lookup.phrases.stamina.boots }, { false, true })
end

-- Two professions with a recipe of one name: the build must not trip over it.
local function testSameNameInTwoProfessions()
  local lookup = built(nil, {
    { 101, ENCH, "Enchant Weapon - Insight", false, false },
    { 102, TAILOR, "Insight", false, false },
  })
  Assert.equal(lookup.phrases.insight.any, true)
  Assert.same({ lookup.links[101], lookup.links[102] }, { ENCH, TAILOR })
end

-- A recipe learned a moment ago and not in the list is stored between two steps of the build, before
-- or after the build looked for its name.
local function testUnlistedRecipeStoredDuringBuild()
  local at, steps = 0, 1
  while at < steps do
    at = at + 1
    local ns, db = Book.load()
    local crafter, names = db.characters[Book.CRAFTER], db.catalog[ENCH].names
    equalAgility(db)
    local recipe, step = { name = names[SUPERIOR_AGILITY], prof = ENCH }, 0
    names[SUPERIOR_AGILITY], crafter.recipes[SUPERIOR_AGILITY] = nil, nil
    crafter.learnt = { [SUPERIOR_AGILITY] = true }
    local lookup = Book.lookup(ns, db, function()
      step = step + 1
      if step == at then
        crafter.recipes[SUPERIOR_AGILITY], crafter.learnt = recipe, nil
      end
    end)
    steps = step
    Assert.truthy(lookup or at > 1, "stored at once: known, so the rest still silences")
    Assert.equal(lookup and lookup.links[GREATER_AGILITY], nil, "stored at step " .. at)
  end
end

-- One rule per row (spec 7.1, 7.3), each on a book of its own. A request for `asked` is silent while
-- nobody knows a recipe, and alerts once a character knows `known`: without its rule, the row would
-- silence a request the player can fill. probe = the path to the answer in the lookup.
local PROC = "A proc." -- a loaded text without an amount: only the rank can answer
local SP_30 = { "Enchant Weapon - Spell Power", "Adds up to 30 spell power." }
local SP_30_2H = { "Enchant 2H Weapon - Spell Power", "Adds up to 30 spell power." }
local MIGHTY_30 = { "Enchant Weapon - Mighty Spell Power", "Adds up to 30 spell power." }
local MIGHTY_30_2H = { "Enchant 2H Weapon - Mighty Spell Power", "Adds up to 30 spell power." }
local AGILITY_5 = { "Enchant Bracer - Agility", "Increase Agility by 5." }
local GREATER_5 = { "Enchant Bracer - Greater Agility", "Increase Agility by 5." }
local STAMINA_3 = { "Enchant Chest - Major Stamina", "Increase Stamina by 3." }
local STATS_3 = { "Enchant Chest - Greater Stats", "Increase all stats by 3." }
local KNOWN_ANSWERS = {
  { "false wins over true", { SP_30, SP_30_2H }, { MIGHTY_30_2H }, { "amounts", "sp", 30, "any" } },
  { "no slot: the same amount on the own slot", { AGILITY_5 }, { GREATER_5 }, { "amounts", "agility", 5, "any" } },
  { "name and slot: the same amount under another name", { STAMINA_3 }, { STATS_3 }, { "phrases", "major stamina", "chest" } },
  { "all stats give each stat", { STAMINA_3 }, { STATS_3 }, { "amounts", "stamina", 3, "chest" } },
  { "no text on the named slot", { SP_30 }, { { MIGHTY_30_2H[1], false } }, { "amounts", "sp", 30, "2h" } },
  {
    "the short name may be short for another recipe",
    { { "Enchant Weapon - Fiery Weapon", false } },
    { { "Orb of the Fiery", false } },
    { "phrases", "fiery", "any" },
  },
  {
    "riding may be short for another recipe",
    { { "Enchant Gloves - Riding Skill", false } },
    { { "Rod of Riding Speed", false } },
    { "phrases", "riding", "any" },
  },
  {
    "no slot: the same amount on another slot",
    { AGILITY_5 },
    { { "Enchant Boots - Agility", "Increase Agility by 5." } },
    { "amounts", "agility", 5, "any" },
  },
  {
    "no slot: the same amount of all stats on another slot",
    { AGILITY_5 },
    { { "Enchant Chest - Stats", "Increase all stats by 5." } },
    { "amounts", "agility", 5, "any" },
  },
  {
    "the same amount is enough",
    { AGILITY_5 },
    { { "Enchant Bracer - Nimbleness", "Increase Agility by 5." } },
    { "amounts", "agility", 5, "bracer" },
  },
  {
    "the same rank is enough",
    { { "Enchant Bracer - Greater Stamina", PROC } },
    { { "Enchant Bracer - Advanced Stamina", PROC } },
    { "phrases", "greater stamina", "bracer" },
  },
  {
    "every known rank counts",
    { { "Enchant Bracer - Advanced Agility", PROC } },
    { { "Enchant Bracer - Superior Agility", PROC }, { "Enchant Bracer - Greater Agility", PROC } },
    { "phrases", "advanced agility", "bracer" },
  },
  {
    "every known amount counts",
    { AGILITY_5 },
    { GREATER_5, { "Enchant Bracer - Lesser Agility", "Increase Agility by 3." } },
    { "amounts", "agility", 5, "bracer" },
  },
  {
    "healing answers a request for spell power whose own amount cannot be read",
    { { "Enchant Boots - Spell Power", "Increase damage by up to 6, healing by up to 6." } },
    { { "Enchant Boots - Arcana", "Adds up to 6 spell power." } },
    { "phrases", "spell power", "boots" },
  },
  { "a weapon enchant goes on a two-hander", { SP_30_2H }, { MIGHTY_30 }, { "amounts", "sp", 30, "2h" } },
  { "weapon: the same on a weapon", { SP_30 }, { MIGHTY_30 }, { "amounts", "sp", 30, "weapon" } },
  { "weapon: the same on a weapon, also asked for a two-hander", { SP_30, SP_30_2H }, { MIGHTY_30 }, { "amounts", "sp", 30, "weapon" } },
  { "weapon: only two-handers have it", { SP_30_2H }, { MIGHTY_30_2H }, { "amounts", "sp", 30, "weapon" } },
}
-- A known enchant that gives 5 answers a request for 5 across these slots and stats as well.
for _, pair in ipairs({
  { "Off-Hand", "Spirit", "Shield", "Spirit", "offhand", "spirit" },
  { "Off-Hand", "Spirit", "Weapon", "Spirit", "offhand", "spirit" },
  { "Shield", "Spirit", "Off-Hand", "Spirit", "shield", "spirit" },
  { "Boots", "Spell Power", "Boots", "Spirit", "boots", "sp" },
  { "Boots", "Healing", "Boots", "Spell Power", "boots", "healing" },
  { "Boots", "Armor", "Boots", "Defense", "boots", "armor" },
  { "Boots", "Defense", "Boots", "Armor", "boots", "defense" },
}) do
  local slot, stat, knownSlot, knownStat, class, family = unpack(pair)
  KNOWN_ANSWERS[#KNOWN_ANSWERS + 1] = {
    slot .. " " .. stat .. " and " .. knownSlot .. " " .. knownStat,
    { { "Enchant " .. slot .. " - " .. stat, "Increase " .. stat .. " by 5." } },
    { { "Enchant " .. knownSlot .. " - Greater " .. knownStat, "Increase " .. knownStat .. " by 5." } },
    { "amounts", family, 5, class },
  }
end

local function testKnownAnswers()
  -- The IDs rotate, so of any two recipes each is read first once: the order must not matter.
  local function probe(case, ids, isKnown)
    local rows = {}
    for group = 2, 3 do
      for _, recipe in ipairs(case[group]) do
        rows[#rows + 1] = { ids[#rows + 1], ENCH, recipe[1], recipe[2], group == 3 and isKnown }
      end
    end
    -- Something to refuse in every book: without it Build returns nil, and any row would alert.
    rows[#rows + 1] = { MOONCLOTH_BAG, TAILOR, "Mooncloth Bag", false, false }
    local value = select(2, built(nil, rows))
    Assert.truthy(value, case[1] .. ": a lookup")
    for _, key in ipairs(case[4]) do
      value = value and value[key]
    end
    return value
  end
  for _, case in ipairs(KNOWN_ANSWERS) do
    for _, ids in ipairs({ { 101, 102, 103 }, { 102, 103, 101 }, { 103, 101, 102 } }) do
      Assert.equal(probe(case, ids, false), true, case[1] .. ": nobody knows it")
      Assert.falsy(probe(case, ids, true), case[1])
    end
  end
end

-- Only the exact rank answers (the user's rule, 2026-12-28). A name without a rank word has a rank of its
-- own, which a link asks for; typed, it may mean any. While a text is missing, any rank answers.
local function testExactRank()
  local function agility(asked, known, text)
    local lookup = built(nil, {
      { 101, ENCH, "Enchant Bracer - " .. asked, text, false },
      { 102, ENCH, "Enchant Bracer - " .. known, text, true },
      { MOONCLOTH_BAG, TAILOR, "Mooncloth Bag", false, false },
    })
    local want = lookup.phrases[string.lower(asked)] or {}
    return { want.bracer == true, want.any == true, lookup.links[101] == ENCH }
  end
  Assert.same(agility("Lesser Agility", "Agility", PROC), { true, true, true }, "a stronger one")
  Assert.same(agility("Superior Agility", "Agility", PROC), { true, true, true }, "a weaker one")
  Assert.same(agility("Agility", "Lesser Agility", PROC), { false, false, true }, "typed: any rank; linked: its own")
  Assert.same(agility("Agility", "Agility Skill", PROC), { false, false, false }, "both without a rank word")
  Assert.same(agility("Lesser Agility", "Agility", false), { false, true, false }, "no texts: any rank on the slot")
end

-- A name of rank words only does not say what it gives.
local function testRankWordsOnly()
  local lookup = built(nil, {
    { 101, ENCH, "Enchant Boots - Greater Power", false, false },
    { 102, TAILOR, "Mooncloth Bag", false, false },
  })
  Assert.equal(lookup.phrases["mooncloth bag"], TAILOR)
  Assert.equal(lookup.phrases["greater power"], nil)
  Assert.equal(lookup.links[101], nil)
end

-- The same recipe under a second ID: a link to either one can be filled.
local function testSameNameUnderAnotherId()
  local function link(isKnown)
    return built(nil, { { 101, TAILOR, "Runecloth Bag", false, false }, { 102, TAILOR, "Runecloth Bag", false, isKnown } }).links[101]
  end
  Assert.equal(link(false), TAILOR)
  Assert.equal(link(true), nil)
end

-- Spec 5.2 and 8: a profession in doubt does not silence its muted recipes either.
local function testMutedInDoubt()
  local function crusader(unsure)
    return built(function(crafter)
      crafter.recipes[CRUSADER] = { name = "Enchant Weapon - Crusader", prof = ENCH, muted = true }
      crafter.professions[ENCH].unsure = unsure
    end).phrases.crusader
  end
  Assert.equal(crusader(nil).any, true)
  Assert.equal(crusader(true), nil)
end

local function testProfessionNobodyHas()
  local lookup = built(function(crafter)
    crafter.professions[TAILOR] = nil
  end)
  Assert.truthy(crusaderIsSilent(lookup))
  Assert.equal(lookup.phrases["mooncloth bag"], nil)
end

local function testNothingToSilence()
  local function noCatalog(_, db)
    db.catalog = nil
  end
  local function otherBuild(_, db)
    db.catalog[ENCH].build, db.catalog[TAILOR].build = "1", "1"
  end
  for _, change in ipairs({ noCatalog, otherBuild }) do
    local _, lookup = built(change)
    Assert.equal(lookup, nil)
  end
end

-- A crafter who knows every listed enchant: nothing can be silenced, but EnchantAsk still reads what they give.
local function testNothingToSilenceButGiven()
  local _, lookup =
    built(nil, { { 101, ENCH, "Enchant Bracer - Greater Spellpower", "Permanently enchant Bracers to add 16 to spell power.", true } })
  Assert.truthy(lookup)
  Assert.equal(next(lookup.links) or next(lookup.phrases), nil)
  Assert.equal(lookup.given.sp.bracer[16], 101)
  Assert.same(lookup.unread, {})
  _, lookup = built(nil, { { 101, ENCH, "Enchant Weapon - Agility", false, true } })
  Assert.equal(lookup, nil, "a missing text gives nothing")
end

return function()
  testWords()
  testBook()
  testLinkedEnchant()
  testLookupWithoutLinks()
  testLearnt()
  testLearntWithoutName()
  testStoredWithoutName()
  testDoubts()
  testScope()
  testMarksSettleDuringBuild()
  testRecipesChangeDuringBuild()
  testListChangesDuringBuild()
  testStoredNameInAnotherLanguage()
  testMuted()
  testMissingText()
  testAmounts()
  testSpellDamageOfHealingTexts()
  testEnchantNameShortForOtherRecipe()
  testKnownOnUnusualSlot()
  testSameNameInTwoProfessions()
  testUnlistedRecipeStoredDuringBuild()
  testKnownAnswers()
  testExactRank()
  testRankWordsOnly()
  testSameNameUnderAnotherId()
  testMutedInDoubt()
  testProfessionNobodyHas()
  testNothingToSilence()
  testNothingToSilenceButGiven()
  Wow.reset()
end
