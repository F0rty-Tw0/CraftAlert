local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- Forever: a request for an enchant by stat and slot, without a profession word ("LF 16sp bracer"),
-- goes to the enchanter and not to the tailor who makes bracers (user complaint 2026-12-28).
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR
local BARE, GEAR = "profession:" .. ENCH, "profession:" .. TAILOR
local expect = Fixture.expect

-- { recipeID, profession, name, effect text, known }
local ROWS = {
  { 1, ENCH, "Enchant Bracer - Greater Spellpower", "Permanently enchant Bracers to add 16 to spell power.", true },
  { 2, ENCH, "Enchant Bracer - Spell Power", "Permanently enchant bracers to add up to 12 damage to spells.", false },
  {
    3,
    ENCH,
    "Enchant Bracer - Healing Power",
    "Permanently enchant bracers to increase the effects of your healing spells by up to 24 and the effects of your damage spells by up to 8.",
    true,
  },
  { 4, ENCH, "Enchant Bracer - Mana Regeneration", "Permanently enchant bracers to restore 4 mana every 5 seconds.", true },
  { 5, ENCH, "Enchant Bracer - Superior Deflection", "Permanently enchant bracers to give +9 defense skill.", true },
  { 6, ENCH, "Enchant Bracer - Intellect", "Permanently enchant bracers to give +5 Intellect.", true },
  { 7, ENCH, "Enchant Bracer - Superior Intellect", "Permanently enchant bracers to give +9 Intellect.", true },
  { 8, ENCH, "Enchant 2H Weapon - Spellblasting", "Permanently enchant a 2H Weapon to add 65 Spell Power.", true },
  {
    9,
    ENCH,
    "Enchant 2H Weapon - Mighty Healing Power",
    "Permanently enchant a two-handed melee weapon to increase healing by up to 100 and damage by up to 34.",
    true,
  },
  { 10, ENCH, "Enchant Weapon - Spell Power", "Permanently enchant a Melee Weapon to add up to 30 damage to spells.", false },
  { 11, ENCH, "Enchant Cloak - Greater Defense", "Permanently enchant a cloak to give 60 additional armor.", true },
  { 12, ENCH, "Enchant Cloak - Superior Defense", "Permanently enchant a cloak to give 70 additional armor.", false },
  { 13, ENCH, "Enchant Cloak - Lesser Fire Resistance", "Permanently enchant a cloak so that it increases resistance to fire by 10.", true },
  { 14, ENCH, "Enchant Cloak - Fire Resistance", "Permanently enchant a cloak to give 12 Fire Resistance.", true },
  { 15, ENCH, "Enchant Cloak - Resistance", "Permanently enchant a cloak to give 3 to all resistances.", true },
  { 16, ENCH, "Enchant Cloak - Dodge", "Permanently enchant a cloak to give a 1% chance to dodge.", false },
  { 17, ENCH, "Enchant Cloak - Stealth", "Permanently enchant a cloak to give an increase to your stealth as if you were 1 level higher.", false },
  { 18, ENCH, "Enchant Cloak - Subtlety", "Permanently enchant a cloak to decrease threat caused by the wearer by 2%.", false },
  {
    19,
    ENCH,
    "Enchant Gloves - Healing Power",
    "Permanently enchant gloves to increase the caster's healing spells by up to 35 and damage spells by up to 12.",
    false,
  },
  {
    20,
    ENCH,
    "Enchant Weapon - Crusader",
    "Permanently enchant a melee weapon so that often when attacking in melee it heals for 100 and increases Strength by 100 for 15 sec.",
    true,
  },
  { 21, ENCH, "Enchant Weapon - Agility", "Permanently enchant a melee weapon to increase agility by 15.", true },
  { 22, ENCH, "Enchant 2H Weapon - Agility", "Permanently enchant a two-handed melee weapon to increase agility by 25.", true },
  { 23, ENCH, "Enchant Cloak - Lesser Agility", "Permanently enchant a cloak to give 5 Agility.", true },
  { 24, ENCH, "Enchant Gloves - Fire Power", "Permanently enchant gloves to increase fire damage by up to 20.", true },
  { 25, ENCH, "Enchant Gloves - Holy Power", "Permanently enchant gloves to increase Holy damage by up to 20.", true },
  { 26, ENCH, "Enchant Gloves - Shadow Power", "Permanently enchant gloves to increase shadow damage by up to 20.", false },
  { 27, ENCH, "Enchant Gloves - Lesser Fire Power", "Permanently enchant gloves to increase fire damage by up to 5.", false },
  { 31, TAILOR, "Runed Wraps", false, true },
  { 32, TAILOR, "Woven Mitts", false, true },
  { 33, TAILOR, "Woven Drape", false, true },
  { 34, TAILOR, "Woven Gown", false, true },
  { 35, TAILOR, "Woven Sack", false, true },
  { 36, TAILOR, "Stitched Wraps", false, true },
  { 37, TAILOR, "Stitched Mitts", false, true },
  { 38, TAILOR, "Stitched Drape", false, true },
  { 39, TAILOR, "Stitched Gown", false, true },
}
-- The tailor's items, two per slot, so a slot word alone is a lead for the profession.
local ITEMS = {
  [31] = { "INVTYPE_WRIST", 4, 1 },
  [32] = { "INVTYPE_HAND", 4, 1 },
  [33] = { "INVTYPE_CLOAK", 4, 1 },
  [34] = { "INVTYPE_ROBE", 4, 1 },
  [35] = { "INVTYPE_BAG", 1, 0 },
  [36] = { "INVTYPE_WRIST", 4, 1 },
  [37] = { "INVTYPE_HAND", 4, 1 },
  [38] = { "INVTYPE_CLOAK", 4, 1 },
  [39] = { "INVTYPE_ROBE", 4, 1 },
}
-- Two one-handed swords for a smith (testWeaponKinds).
local SWORDS = { [41] = { "INVTYPE_WEAPON", 2, 7 }, [42] = { "INVTYPE_WEAPON", 2, 7 } }

-- → ns, index. change(crafter, db) edits the saved data before the build.
local function open(change)
  local ns, db = Book.load(ROWS)
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = ITEMS[itemID] or SWORDS[itemID]
      if item then
        return itemID, "type", "subtype", item[1], 0, item[2], item[3]
      end
    end,
  })
  local crafter = db.characters[Book.CRAFTER]
  for id in pairs(ITEMS) do
    crafter.recipes[id].item = id
  end
  if change then
    change(crafter, db)
  end
  return ns, Book.start(ns, db)
end

local function openWithoutEnchanter()
  return open(function(crafter)
    crafter.professions[ENCH] = nil
    for id = 1, 27 do
      crafter.recipes[id] = nil
    end
  end)
end

local function enchant(id)
  return "item:" .. string.lower(ROWS[id][3])
end

local function expectRows(ns, rows)
  for _, row in ipairs(rows) do
    expect(ns, row[1], row[2])
  end
end

local function testKnownAmount()
  local ns = open()
  expectRows(ns, {
    { "LF 16sp bracer", enchant(1) },
    { "wtb 16sp bracer", enchant(1) },
    { "need 16sp to bracers", enchant(1) },
    { "anyone 16sp bracer", enchant(1) },
    { "LF bracer 16 sp", enchant(1) },
    { "LF bracers +16 spell dmg", enchant(1) },
    { "LF sp 16 to my bracers", enchant(1) },
    { "LF enchanter for 16 sp bracers", enchant(1) },
    { "LF 24 healing bracer", enchant(3) },
    { "LF 9 def bracer", enchant(5) },
    { "LF 65sp 2h", enchant(8) }, -- its name holds no stat
    { "LF 65 sp for 2h", enchant(8) }, -- "for 2h" is no time after an amount
    { "LF 65 sp on 2 hand", enchant(8) },
    { "LF 65sp to my weapon", enchant(8) }, -- only a two-hander takes 65
    { "LF 65sp 2h weapon", enchant(8) },
    { "LF weapon 2h 65sp", enchant(8) },
    { "LF 100 healing 2h", enchant(9) },
    { "LF 60 armor cloak", enchant(11) },
    { "LF 12 fire res cloak", enchant(14) },
    { "LF 10 fire resist cloak", enchant(13) },
    { "LF 3 all res cloak", enchant(15) },
    { "LF 4mp5 bracer", enchant(4) },
    { "LF mp5 bracer", enchant(4) },
    { "LF 16+ sp bracer", enchant(1) }, -- "or more"
    { "LF 16+ spell power bracer", enchant(1) },
    { "LF bracer 16+ sp", enchant(1) },
    { "LF 16+sp bracer", enchant(1) },
    { "LF 16 + sp bracer", enchant(1) },
    { "LF 16 +spell power bracer", enchant(1) },
    { "LF bracer 16+sp", enchant(1) },
    { "LF 16+sp bracer, back in 5", enchant(1) },
    { "LF 16+sp bracer back in 5", enchant(1) },
    { "LF 16++sp bracer", GEAR },
    { "LF 16, +sp bracer", GEAR },
    { "LF 16: sp bracer", GEAR },
    { "LF sp 5+int bracer", enchant(7) }, -- the number belongs to the stat before it
    { "LF 16 / sp bracer", GEAR }, -- any other sign parts the two
    { "LF 15 agil weapon", enchant(21) },
    { "LF 25agil 2h", enchant(22) },
  })
  local result = expect(ns, "LF 16 spell power bracer pls", enchant(1))
  Assert.equal(result and result.prof, ENCH)
  Assert.equal(Fixture.why(expect(ns, "LF 5 int bracer", enchant(6))), "lf+bracer+int")
end

-- The exact amount beats the best enchant, and the best one answers an amount no enchant of the book gives.
local function testExactFirst()
  local ns = open()
  expectRows(ns, {
    { "LF 5 int bracer", enchant(6) },
    { "LF 9 int bracer", enchant(7) },
    { "LF 7 int bracer", enchant(7) },
    { "LF int bracer", enchant(7) },
    { "LF superior 5 int bracer", enchant(7) }, -- the rank word rules the exact one out
    { "LF 12 sp bracer", "stop:cannotMake" }, -- the book lists it, nobody knows it, and only the exact one counts
    { "LF 8 sp bracer", enchant(1) },
    { "LF 15 fire res cloak", enchant(14) },
    { "LF 5 int bracer, 60 armor cloak", enchant(6) },
    { "LF 80 sp weapon, 60 armor cloak", enchant(11) }, -- the ask somebody can fill
  })
end

-- "Spellpower" is the short name of Bracer - Greater Spellpower, but beside an amount and a slot it only
-- says the stat.
local function testShortNameInAsk()
  local ns = open()
  expectRows(ns, {
    { "LF 65 spellpower 2h", enchant(8) },
    { "LF 65 spellpower weapon", enchant(8) },
    { "LF 20 spellpower gloves", BARE },
    { "LF 20 spellpower gloves and bag", "item:35" },
    { "LF 16 spellpower bracer", enchant(1) },
    { "LF spellpower bracer", enchant(1) },
    { "LF spellpower, 65 sp 2h", enchant(1) }, -- a name of its own
    { "LF 65 spellpower, 2h", enchant(1) },
    { "LF runed bag, 65 spellpower 2h", enchant(8) }, -- Runed Wraps are no bag, so that name is dropped
    { "LF 65 spellpower 2h back in 5", enchant(8) },
    { "LF 65 spellpower 2h, back in 5", enchant(8) },
  })
  ns = open(function(_, db)
    db.settings.professionWordAlerts = false
  end)
  expect(ns, "LF 20 spellpower gloves", enchant(1), "nothing answers the ask, so the name counts")
end

-- A rank word rules the exact enchant out, but the line still asks for an enchant.
local function testRefusedRank()
  local ns = open()
  expectRows(ns, {
    { "LF superior 16 sp bracer", BARE },
    { "LF 60 armor cloak superior", BARE },
    { "LF superior 65 sp 2h", BARE },
    { "LF greater 16 sp bracer", enchant(1) },
    { "LF tailor superior 16 sp bracer", GEAR },
    { "LF superior 16 sp bracer and bag", "item:35" },
  })
end

-- The setting "Profession-word alerts" also covers a lead for the enchanter without a recipe.
local function testProfessionWordsOff()
  local ns = open(function(_, db)
    db.settings.professionWordAlerts = false
  end)
  expectRows(ns, {
    { "LF 20 sp gloves", "stop:nomatch" },
    { "LF superior 16 sp bracer", "stop:nomatch" },
    { "LF 8 sp bracer", enchant(1) },
    { "LF 16 sp bracer", enchant(1) },
    { "LF 20 sp gloves and bag", "item:35" },
    { "LF 20 sp gloves and 8 sp bracer", enchant(1) }, -- the best known one of either ask
    { "LF 8 sp bracer and 20 sp gloves", enchant(1) },
  })
end

-- An enchant nobody gives exactly leaves the rest of the line to whoever can make it.
local function testSecondWant()
  local rows = {
    { "LF 30sp weapon and bag", "item:35" },
    { "LF 30sp weapon, bag", "item:35" },
    { "LF bag and 30sp weapon", "item:35" },
    { "LF 20 sp gloves and a 16 slot bag", "item:35" },
    { "LF 8 sp bracer and bag", "item:35" },
    { "LF 70 armor cloak and robe", GEAR },
    { "LF 20 sp gloves and cloth bracers", GEAR },
    { "LF 20 sp gloves cloth, 100 mana chest", GEAR },
    { "LF 20 sp gloves, also LF tailor", GEAR },
  }
  local ns = open()
  expectRows(ns, rows)
  expectRows(ns, {
    { "LF 16 sp bracer and bag", enchant(1) }, -- the exact enchant wins
    { "LF 80 sp weapon, 60 armor cloak and bag", enchant(11) },
    { "LF 20 sp gloves and bracer", BARE }, -- spell power for both
    { "LF 20 sp gloves, 100 mana chest", BARE },
    { "LF 20 sp gloves for my tailor", BARE },
    { "LF 20 sp gloves for my cloth alt", BARE }, -- the wearer
    { "LF 20 sp gloves, cloth wearer here", BARE },
    { "LF 20 sp gloves, back in 5", BARE },
    { "LF 20 sp gloves back in 5", BARE },
    { "LF 20 sp gloves, hand over mats", BARE },
    { "LF 20 sp gloves hand over mats", BARE },
    { "LF 20 sp gloves and head enchant", BARE },
    { "LF 30sp weapon", "stop:cannotMake" },
    { "LF 70 armor cloak", "stop:cannotMake" },
  })
  ns = openWithoutEnchanter()
  expectRows(ns, rows)
  expectRows(ns, {
    { "LF 16 sp bracer and bag", "item:35" },
    { "LF 20 sp gloves", "stop:nomatch" },
    { "LF 20 sp gloves for my cloth alt", "stop:nomatch" },
  })
end

-- A stat that needs no amount: any known enchant of that stat and slot is the one asked for, whatever else
-- the line wants.
local function testBareStatBesideGear()
  local ns = open(function(crafter)
    for id = 16, 18 do
      crafter.recipes[id] = { name = ROWS[id][3], prof = ENCH }
    end
  end)
  expectRows(ns, {
    { "LF mp5 bracers and bag", enchant(4) },
    { "LF bag and mp5 bracer", enchant(4) },
    { "WTB mp5 bracer, also a robe", enchant(4) },
    { "LF dodge cloak", enchant(16) },
    { "LF dodge cloak and bag", enchant(16) },
    { "LF stealth cloak, robe", enchant(17) },
    { "LF subtlety cloak", enchant(18) },
    { "LF subtlety cloak and bag", enchant(18) },
    { "WTB bag, subtlety cloak", enchant(18) },
    { "LF 2% threat cloak and bag", enchant(18) }, -- the text of Subtlety speaks of threat
    { "LF bracer, mp5", GEAR },
    { "LF shadowy bracer mp5", GEAR }, -- may be an item nobody here knows
  })
  ns = open()
  expectRows(ns, {
    { "LF dodge cloak and bag", "item:35" }, -- nobody knows it
    { "LF subtlety cloak, bag", "item:35" },
  })
end

-- "LF armor to shield": beside a shield, or with a linking word before a cloak, "armor" is the stat.
local function testBareArmor()
  local ns = open(function(crafter, db)
    crafter.recipes[51] = { name = "Enchant Shield - Lesser Protection", prof = ENCH }
    db.catalog[ENCH].names[51] = crafter.recipes[51].name
    db.catalog[ENCH].texts[51] = "Permanently enchant a shield to give 30 additional armor."
  end)
  local SHIELD = "item:enchant shield - lesser protection"
  expectRows(ns, {
    { "LF armor to shield", SHIELD },
    { "LF armor shield", SHIELD },
    { "LF armor on my shield", SHIELD },
    { "WTB armor for shield 5g", SHIELD },
    { "LF armour to my shield", SHIELD },
    { "LF shield armor", SHIELD },
    { "LF shield - armor", SHIELD },
    { "LF armor shield, back in 5", SHIELD },
    { "LF armor shield back in 5", SHIELD },
    { "LF 30 armor shield", SHIELD },
    { "LF armor shield enchant", SHIELD },
    { "LF shield armor weapon", SHIELD }, -- a list of enchants
    { "LF shield armor weapons", SHIELD },
    { "LF shield armor boots", SHIELD },
    { "LF gloves shield armor", SHIELD },
    { "LF sword, armor shield", SHIELD },
    { "LF armor shield, helm", SHIELD },
    { "LF armor to shield helm", SHIELD },
    -- A weapon may be the slot of the next enchant, and "plate" what the wearer has on.
    { "LF shield armor sword fiery", SHIELD },
    { "LF fiery sword armor shield", SHIELD },
    { "LF fiery on mace shield armor", SHIELD },
    { "WTB shield armor plate tank", SHIELD },
    { "LF shield armor, plate tank", SHIELD },
    { "LF enchant sword armor shield", SHIELD },
    { "LF sword armor shield", SHIELD }, -- a needless alert, the smaller mistake
    { "LF armor to cloak", enchant(11) },
    { "LF armor enchant to my cloak", enchant(11) },
    -- Gear, or two thoughts.
    { "LF armor cloak", GEAR },
    { "LF cloak armor", GEAR },
    { "WTB cloth armor to cloak", GEAR },
    { "LF tailor armor to cloak", GEAR },
    { "LF armor", "stop:nomatch" },
    { "LF plate armor and shield", "stop:nomatch" },
    { "LF plate armor shield", "stop:nomatch" },
    { "LF armor, shield", "stop:nomatch" },
    { "LF shield, armor", "stop:nomatch" },
    { "LF shield armor kit", "stop:nomatch" },
    { "WTB armor shield spike", "stop:nomatch" },
    { "WTB armor shield helm", "stop:nomatch" },
    { "WTB shield armor legs", "stop:nomatch" },
    { "LF helm shield armor", "stop:nomatch" },
    { "WTB tank gear armor shield", "stop:nomatch" },
    { "LF armor on, shield pls", "stop:nomatch" },
    { "LF armor to back", "stop:nomatch" },
    { "LF armor, back in 5", "stop:nomatch" },
    { "LF armor for 2h", "stop:nomatch" },
  })
end

-- While nobody can tell what the known enchants give, one of them may be the one asked for: the enchanter
-- keeps the line, also with "Profession-word alerts" off.
local function testUnknownAmounts()
  local function noList(_, db)
    db.catalog[ENCH].build = "an older build"
  end
  local function noTexts(_, db)
    db.catalog[ENCH].texts = {}
  end
  local function noLookup() end
  for _, change in ipairs({ noList, noTexts, noLookup }) do
    for _, isOn in ipairs({ true, false }) do
      local ns, index = open(function(crafter, db)
        change(crafter, db)
        db.settings.professionWordAlerts = isOn
      end)
      if change == noLookup then
        index.cannot = nil
      end
      expectRows(ns, {
        { "LF 16 sp bracer", BARE },
        { "LF 16 sp bracer and bag", BARE },
        { "LF 60 armor cloak, bag", BARE },
        { "LF mp5 bracer and bag", BARE },
        { "LF 16 spellpower bracer", enchant(1) }, -- its short name
        { "LF 16 spellpower bracer and bag", enchant(1) },
      })
    end
  end
  -- One text missing is a doubt about its slot only.
  local ns = open(function(_, db)
    db.catalog[ENCH].texts[1] = nil
    db.settings.professionWordAlerts = false
  end)
  expectRows(ns, {
    { "LF 16 sp bracer and bag", BARE },
    { "LF 20 sp gloves, 16 sp bracer and bag", BARE },
    { "LF 20 sp gloves and bag", "item:35" },
    { "LF 20 sp gloves", "stop:nomatch" },
  })
  local other, index = openWithoutEnchanter()
  index.cannot = nil
  expectRows(other, {
    { "LF 16 sp bracer and bag", "item:35" },
    { "LF 16 sp bracer", "stop:nomatch" },
  })
end

-- A slot with a stat it has enchants for is a second enchant, not gear, when an enchanter can answer.
local function testSecondEnchant()
  local ns = open()
  expectRows(ns, {
    { "LF 20 sp gloves and resist cloak", BARE },
    { "LF 20 sp gloves, resist cloak pst", BARE },
    { "LF resist cloak and 20 sp gloves", BARE },
    { "LF 20 sp gloves and fire res cloak", BARE },
    { "LF 20 sp gloves and resist to my cloak", BARE },
    { "LF 20 sp gloves and cloak resist", BARE },
    { "LF 20 sp gloves and resist cloak back in 5", BARE },
    { "LF 20 sp gloves and resist cloak, back in 5", BARE },
    { "LF 22 int weapon and herb gloves", BARE },
    { "LF 22 int weapon and holy dmg gloves", BARE },
    { "LF 100 hp chest and def bracer", enchant(5) }, -- a name without its amount
    { "LF 20 sp gloves and absorb chest", BARE },
    { "LF 30sp weapon and ac cloak", BARE },
    { "LF 30sp weapon and armour cloak", BARE },
    { "LF 30sp weapon and defence bracer", enchant(5) },
    { "LF 30sp weapon and runspeed boots", BARE },
    { "LF 30sp weapon, ac, cloak", GEAR },
    { "LF absorb chest, 20 sp gloves", BARE },
    { "LF 20 sp gloves, absorb, chest", GEAR },
    { "LF 22 int weapon and riding gloves", BARE },
    { "LF 22 int weapon and riding skill gloves", BARE },
    { "LF 20 sp gloves and resist cloak and bag", "item:35" },
    { "LF 20 sp gloves, resist, cloak", GEAR },
    { "LF 20 sp gloves and cloak, resist", BARE }, -- a slot of the list (testSlotList)
    { "LF 20 sp gloves and resist cloak, hand over mats", BARE },
    { "LF 20 sp gloves and resist cloak hand over mats", BARE },
    { "LF 20 sp gloves and healing cloak", GEAR }, -- no enchant puts healing on a cloak
    { "LF 22 int weapon and healing robe", GEAR },
    { "LF 20 sp gloves and cloth cloak resist", GEAR },
  })
  ns = open(function(crafter)
    crafter.recipes[5] = nil
  end)
  expectRows(ns, {
    { "LF 100 hp chest and def bracer", BARE }, -- nobody knows it
    { "LF 30sp weapon and defence bracer", BARE },
  })
  -- Without a lead for the enchanter the tailor keeps such a slot, as in "LF healing bracers".
  local rows = {
    { "LF 20 sp gloves and resist cloak", GEAR },
    { "LF 20 sp gloves and healing bracers", GEAR },
    { "LF 20 sp gloves and bracers", GEAR },
  }
  expectRows(openWithoutEnchanter(), rows)
  expect(openWithoutEnchanter(), "LF 20 sp gloves, bracer def", GEAR)
  ns = open(function(_, db)
    db.settings.professionWordAlerts = false
  end)
  expectRows(ns, rows)
  expect(ns, "LF 20 sp gloves, bracer def", enchant(5))
  expect(ns, "LF 8 sp bracer and resist cloak", enchant(1), "the best known enchant needs no such lead")
  expect(ns, "LF superior 8 sp bracer and resist cloak", GEAR, "a rank word rules that enchant out")
end

-- The piece that gets the enchant and the customer's own things are no second want.
local function testOwnPiece()
  local ns = open()
  expectRows(ns, {
    { "LF 100 mana chest for my robe", BARE },
    { "LF 100 mana chest on my robe", BARE },
    { "LF 100 mana chest, its for my cloth robe", BARE },
    { "LF 100 mana chest on a robe", BARE },
    { "LF 100 mana chest, hop on, robe", GEAR },
    { "LF 20 sp gloves on my cloth gloves", BARE },
    { "LF 20 sp gloves on cloth gloves", BARE },
    { "LF 20 sp gloves, i have the shards in my bag", BARE },
    { "LF 30sp weapon, have mats in bag", BARE },
    { "LF 30sp weapon, mats in a bag", BARE },
    { "LF 30sp weapon, in, bag", "item:35" },
    { "LF 30sp weapon in org, bag", "item:35" },
    { "LF 20 sp gloves for my alt and robe", GEAR },
    { "LF 20 sp gloves for my alt, robe", GEAR },
    { "LF 20 sp gloves, someone to craft my robe", GEAR },
    { "LF 20 sp gloves and work on a robe", GEAR },
    { "LF 20 sp gloves for my robe and bag", "item:35" },
  })
  expect(openWithoutEnchanter(), "LF 20 sp gloves for my robe", GEAR)
end

-- "LF 30sp weapon + gloves + cloak": the slots behind an enchant nobody has are the enchanter's too (the user's
-- rule, 2026-12-28). A piece named in any other way is gear.
local function testSlotList()
  local ns = open()
  expectRows(ns, {
    { "LF 40 sp weapon + gloves + cloak", BARE },
    { "LF 40 sp weapon + cloak", BARE },
    { "LF 40 sp weapon & cloak", BARE },
    { "LF 40 sp weapon, cloak, bracers", BARE },
    { "LF 40 sp weapon + boots + cloak pst", BARE },
    { "LF 40 sp weapon and cloak", BARE },
    { "LF 40 sp weapon and cloak, back in 5", BARE },
    { "LF 40 sp weapon and cloak back in 5", BARE },
    { "LF 40 sp 2h + cloak", enchant(8) }, -- the best known one
    { "LF 40 sp weapon + 8 sp bracer + cloak", enchant(1) },
    { "LF 40 sp weapon" .. string.rep(" + cloak", 8), BARE },
    { "LF 40 sp weapon" .. string.rep(" + cloak", 9), GEAR }, -- so long a list is no clear want
    { "LF 40 sp weapon and a cloak", GEAR },
    { "LF 40 sp weapon and 2 cloaks", GEAR },
    { "LF 40 sp weapon and two cloaks", GEAR },
    { "LF 40 sp weapon, back, cloak", GEAR },
    { "LF 40 sp weapon and cloth cloak", GEAR },
    { "LF 40 sp weapon and cloak cloth", GEAR },
    { "LF 40 sp weapon + robe", GEAR },
    { "LF 40 sp weapon and robe", GEAR },
    { "LF 40 sp weapon + cloak + bag", "item:35" },
    { "LF 40 sp weapon, need cloak crafted", GEAR },
    { "LF 40 sp weapon, tailor for cloak", GEAR },
    { "LF 40 sp weapon and cloak, cloth wearer here", BARE },
    -- To be made, so gear: the word stands right behind the slot, or before the list it is on.
    { "LF 40 sp weapon and cloak crafted", GEAR },
    { "LF 40 sp weapon + boots + cloak crafted", GEAR },
    { "LF 40 sp weapon and cloak made, have all mats", GEAR },
    { "LF enchanter for 40 sp weapon and cloak made by tailor", GEAR },
    { "LF 40 sp weapon, also someone to craft boots and cloak", GEAR },
    { "LF 40 sp weapon, sew boots and cloak for me", GEAR },
    { "LF 40 sp weapon and make me boots and cloak", GEAR },
    { "LF 40 sp weapon, make: boots, cloak", GEAR },
    { "LF 40 sp weapon, make boots and cloak, pls boots and cloak", GEAR }, -- two lists, the first to be made
    { "LF 40 sp weapon and make me boots and cloak, back in 5", GEAR },
    { "LF 40 sp weapon and make me boots and cloak back in 5", GEAR },
    -- Gloves too, though the stat may go on them (the user's rule, 2026-12-28).
    { "LF 40 sp weapon, also need someone to craft gloves", GEAR },
    { "LF 40 sp weapon and gloves crafted", GEAR },
    { "LF 40 sp weapon, make me gloves, back in 5", GEAR },
    { "LF 40 sp weapon, make me gloves back in 5", GEAR },
    { "LF 40 sp weapon, make me gloves and bracers", GEAR },
    -- Small words between the make word and the list, or in it.
    { "LF 40 sp weapon, make me some gloves", GEAR },
    { "LF 40 sp weapon, also need someone to craft me some gloves", GEAR },
    { "LF 40 sp weapon and craft me some bracers", GEAR },
    { "LF 40 sp weapon, also need someone to craft new gloves", GEAR },
    { "LF 40 sp weapon, make me some gloves, back in 5", GEAR },
    { "LF 40 sp weapon, make me some gloves back in 5", GEAR },
    { "LF 40 sp weapon, make me gloves and my bracers", GEAR },
    { "LF 40 sp weapon, craft gloves and a bracer", GEAR },
    { "LF 40 sp weapon, can u craft me? gloves", BARE },
    { "LF 40 sp weapon, craft some boots and cloak", GEAR },
    { "LF 40 sp weapon, crafting my boots and cloak", GEAR },
    { "LF 40 sp weapon, making some boots and cloak", GEAR },
    { "LF 40 sp weapon, sewing boots and cloak", GEAR },
    { "LF 40 sp weapon and cloak sewn", GEAR },
    { "LF 40 sp weapon and cloak tailored", GEAR },
    -- Two slots joined by "and" before the amount.
    { "LF bracers and gloves 40sp", BARE },
    { "LF gloves and weapon 40sp", BARE },
    { "LF someone to make bracers and gloves 40sp", BARE },
    { "LF bracers and gloves 40sp, back in 5", BARE },
    { "LF bracers and gloves 40sp back in 5", BARE },
    { "LF bracers, back and gloves 40sp", GEAR },
    { "LF helm and bracers 40sp", GEAR },
    { "LF cloth pants and gloves 40sp", GEAR },
    { "LF 40 sp weapon and gloves", BARE },
    { "LF 40 sp weapon and gloves, made some gold", BARE },
    { "LF 40 sp weapon, can u craft? gloves", BARE },
    { "LF someone to make 40 sp weapon and gloves", BARE },
    { "LF someone to make gloves + weapon 40sp", BARE }, -- one list with the slot of the ask
    { "LF someone to make bracers + gloves + weapon 40sp", BARE },
    { "LF 40 sp weapon, can u craft gloves enchant", BARE },
    -- Also with small words or other slots before that slot.
    { "LF someone to make gloves and 1h weapon 40sp", BARE },
    { "LF someone to make gloves + main hand 40sp", BARE },
    { "LF someone to make gloves + my weapon 40sp", BARE },
    { "LF someone to make gloves and a weapon 40sp", BARE },
    { "LF someone to make my bracers and my gloves 40sp", BARE },
    { "LF someone to make bracers + boots + weapon 40sp", BARE },
    { "LF someone to make gloves / boots / weapon 40sp", BARE },
    { "LF someone to make gloves / boots / weapon 40sp, back in 5", BARE },
    { "LF someone to make gloves / boots / weapon 40sp back in 5", BARE },
    { "LF someone to make boots + cloak" .. string.rep(" + gloves", 4) .. " + weapon 40sp", BARE },
    { "LF someone to make gloves, back in 5, weapon 40sp", GEAR },
    { "LF someone to make gloves off my main, weapon 40sp", GEAR },
    { "LF someone to make gloves and bracers for me, weapon 40sp", GEAR },
    { "LF 40 sp weapon and cloak, made some gold", BARE },
    { "LF 40 sp weapon and cloak done", BARE },
    { "LF someone to make 40 sp weapon and cloak", BARE },
    { "LF 40 sp weapon, boots, cloak, can u craft", BARE },
    { "LF 40 sp weapon, can u craft it? also boots and cloak", BARE },
    { "LF 40 sp weapon, can u craft? boots and cloak", BARE },
  })
  -- The alert names every piece to be made.
  local why = Fixture.why
  Assert.equal(why(expect(ns, "LF 40 sp weapon, make me gloves and my bracers", GEAR)), "lf+gloves+bracers")
  Assert.equal(why(expect(ns, "LF someone to make gloves and a cloak and weapon 40sp", GEAR)), "lf+gloves+cloak")
  expect(openWithoutEnchanter(), "LF 40 sp weapon + gloves + cloak", GEAR)
  expect(openWithoutEnchanter(), "LF 40 sp weapon and cloak", GEAR)
end

-- A bag the customer has, fills or pays with is no second want; one to be made is.
local function testOwnBag()
  local ns = open()
  for _, talk in ipairs({
    "my bags are full",
    "mats in my linen bag",
    "bags full of mats",
    "can pay with runecloth bags",
    "will tip a bag",
    "can trade silk bags",
    "will give you a tip and pay a bag",
    "my bag is full, back in 5",
    "need to go, my bags are full",
    "mats i need, my bags are full",
    "have mats my bags full",
    "took the mats from my linen bag",
    "will tip a bag, crafter",
    "will tip my linen bag",
    "pay with my bag",
    "can trade my bags",
    "will tip with my bags, back in 5",
    "will tip with my bags back in 5",
    "mats inside my bags",
    "my bags r full",
  }) do
    expect(ns, "LF 20 sp gloves, " .. talk, BARE)
  end
  for _, want in ipairs({
    "need my bags made",
    "craft my bag",
    "someone to make my linen bag",
    "and linen bag",
    "bags with 16 slots",
    "also someone with bags",
    "tip 5g, bag",
    "5g tip, bag",
    "and linen bags full mats",
    "craft my bags full mats",
    "get my bag made",
    "craft me my bags",
    "also my bag needs crafting",
    "finish my linen bags",
    "upgrade my bags, back in 5",
    "upgrade my bags back in 5",
    "and my bags",
    "hop on, my bags",
    "will pay a bag crafter",
    "will pay bag maker",
    "will pay for a bag",
    "will pay my bag maker",
    "5g tip, my bag",
    "also my bags, are you on",
    "bag, full mats",
  }) do
    expect(ns, "LF 20 sp gloves, " .. want, "item:35")
  end
  expect(ns, "LF 20 sp gloves will tip a robe", GEAR, "a robe is often a real want")
end

-- Deflection is the defense of a bracer, also where the line names no amount.
local function testDeflection()
  expectRows(open(), {
    { "LF superior def bracer", enchant(5) },
    { "LF superior defense bracer", enchant(5) },
    { "LF superior def on bracer, back in 5", enchant(5) },
    { "LF superior def on bracer back in 5", enchant(5) },
    { "LF def bracer", enchant(5) },
    { "LF greater def bracer", "stop:nomatch" }, -- a rank nobody knows
    { "LF tailor def bracer", GEAR },
    { "LF defense cloak", enchant(11) },
    { "LF bracers with superior def", enchant(5) },
    { "LF bracers def tip 5g", enchant(5) },
    { "LF bracer def paying well", enchant(5) },
    -- "Definitely".
    { "WTB bracers will def tip", GEAR },
    { "WTB bracers, will def tip", GEAR },
    { "WTB bracers, i'll def tip", GEAR },
    { "WTB bracers ill def tip", GEAR },
    { "WTB bracers would def tip well", GEAR },
    { "WTB cloak will def tip", GEAR },
    { "WTB bracers i'd def tip", GEAR },
    { "WTB bracers id def tip", GEAR },
    { "WTB bracers, we'll def tip", GEAR },
    { "WTB bracers id, def pls", enchant(5) },
    { "LF def bracer, will def tip", enchant(5) },
    { "LF someone who will, def on bracers", enchant(5) },
  })
  local ns = open(function(crafter)
    crafter.recipes[20] = nil
  end)
  expect(ns, "LF crusader and superior def to bracer", enchant(5), "beside an enchant nobody knows")
  expect(ns, "LF crusader on wep and superior def on bracer", enchant(5))
  -- "Deflect" is that defense as well, for a crafter who knows no other one.
  ns = open(function(crafter)
    crafter.recipes[5] = { name = "Enchant Bracer - Minor Deflect", prof = ENCH }
  end)
  expect(ns, "LF def bracer", "item:enchant bracer - minor deflect")
end

-- What a line says about its weapon is no second want, also where a smith makes such weapons.
local function testWeaponKinds()
  local ns, index = open(function(crafter)
    for id in pairs(SWORDS) do
      crafter.recipes[id] = { name = "Old Blade " .. id, prof = Fixture.BS, item = id }
    end
    crafter.professions[Fixture.BS] = crafter.professions[TAILOR]
  end)
  expectRows(ns, {
    { "LF sword", "profession:" .. Fixture.BS },
    { "LF 40 sp weapon, sword", BARE },
    { "LF 40 sp weapon, swords", BARE },
    { "LF 40 sp enchant on my weapon (sword)", BARE },
    { "LF 20 sp gloves and a sword", "profession:" .. Fixture.BS },
  })
  -- Without a lead for the enchanter the smith keeps the line.
  index.professionWordAlerts = false
  expect(ns, "LF 40 sp weapon, also need a sword", "profession:" .. Fixture.BS)
end

-- "LF lvl 40 healing gloves": the number is a level. In "any lvl, 40 healing gloves" it is not.
local function testLevels()
  local ns = open()
  expectRows(ns, {
    { "LF lvl 40 healing gloves", GEAR },
    { "LF level 40 healing gloves", GEAR },
    { "LF lv 40 healing gloves", GEAR },
    { "LF ilvl 40 healing gloves", GEAR },
    { "LF req 40 healing gloves", GEAR },
    { "LF lvl: 40 healing gloves", GEAR },
    { "LF any lvl, 40 healing gloves", BARE },
    { "LF 40 healing gloves lvl 60", BARE },
    { "LF lvl 60 16 sp bracer", enchant(1) },
  })
end

-- A known "Enchant Weapon" whose text the game has not sent yet may give the amount, so the enchant for
-- two-handers does not stand in for it.
local function testMissingWeaponText()
  local ns, index = open(function(_, db)
    db.catalog[ENCH].texts[21] = nil
    db.catalog[ENCH].texts[22] = "Permanently enchant a two-handed melee weapon to increase agility by 15."
  end)
  expectRows(ns, {
    { "LF 15 agi weapon", enchant(21) },
    { "LF enchanter +15 agility weapon", enchant(21) },
    { "LF 15 agi 2h", enchant(22) },
    { "LF 65sp to my weapon", enchant(8) }, -- no known "Enchant Weapon" is named after spell power
  })
  Assert.equal(index.cannot.given.agility.weapon, nil, "its amount is not known")
end

-- Nobody knows one: a bare Enchanting lead, which the "nobody can make it" check may silence.
local function testUnknown()
  local ns, index = open()
  local lookup = index.cannot
  local bare = {
    "LF 20 sp gloves",
    "LF 9 healing gloves",
    "LF gloves 35 healing",
    "LF 30sp weapon",
    "LF 2% threat cloak",
    "LF dodge cloak",
    "LF stealth cloak",
    "LF 100 mana chest",
    "LF 100 hp chest",
    "LF 22 int weapon",
    "LF 15 str weapon", -- a proc (Crusader) gives no strength
  }
  index.cannot = nil
  for _, line in ipairs(bare) do
    expect(ns, line, BARE)
  end
  expect(ns, "LF 70 armor cloak", BARE)
  expect(ns, "LF 16sp bracer", BARE)
  Assert.equal(Fixture.why(expect(ns, "LF 20 sp gloves", BARE)), "lf+gloves+sp")
  index.cannot = lookup
  expectRows(ns, {
    { "LF 20 sp gloves", BARE },
    { "LF 100 mana chest", BARE },
    { "LF 70 armor cloak", "stop:cannotMake" },
    { "LF 30sp weapon", "stop:cannotMake" },
    { "LF dodge cloak", "stop:cannotMake" },
    { "LF 35 healing gloves", "stop:cannotMake" },
  })
end

-- Tailored gear, and lines that may ask for it.
local function testGear()
  local ns = open()
  expectRows(ns, {
    { "LF bracers", GEAR },
    { "LF cloth bracer", GEAR },
    { "LF robe", GEAR },
    { "LF cloak", GEAR },
    { "LF tailor 16sp bracer", GEAR },
    { "LF tailor for bracers 16 sp", GEAR },
    { "LF woven drape", "item:33" },
    { "LF bag", "item:35" },
    { "LF fire res cloak", GEAR }, -- no amount
    { "LF healing gloves", GEAR },
    { "LF sp bracers", GEAR },
    { "LF 16 sp robe", GEAR }, -- no enchant puts spell power on a chest
    { "LF 100 mana robe", GEAR },
    { "LF cloth bracer 16 sp", GEAR },
    { "LF shadowy gloves 20 sp", GEAR }, -- may be an item nobody here knows
    { "LF 2 healing gloves", GEAR }, -- two of them
    { "LF 20 sp gloves cloth", GEAR }, -- an armor type behind the ask
    { "LF gloves 20 sp cloth", GEAR },
    { "LF 20 sp gloves, cloth", BARE },
    { "LF 20 sp gloves leather", BARE }, -- nobody makes leather gloves here
    { "LF 16 sp bracer cloth", enchant(1) },
    { "LF gloves, 20 healing potions", GEAR },
    { "LF gloves 20 healing potions", GEAR },
    { "LF 30 sp helm and gloves", GEAR },
    { "LF gloves |cffffffff|Hitem:999::::|h[Thing]|h|r 20 sp", GEAR },
  })
end

-- .claude/rules/matcher-adjacent-words.md: a break between amount and slot makes two thoughts, and
-- the everyday slot words name none.
local function testBreaksAndEverydayWords()
  local ns = open()
  expectRows(ns, {
    { "LF gloves, 20 sp", GEAR },
    { "LF 20 sp, gloves", GEAR },
    { "LF 20 sp. need gloves", GEAR },
    { "LF gloves - 20 sp", BARE }, -- a hyphen joins
    { "LF gloves: 20 sp", BARE },
    { "LF 16 sp bracer, back in 5", enchant(1) },
    { "LF 16 sp bracer back in 5", enchant(1) },
    { "LF bracers, back in 5", GEAR },
    { "LF 60 armor back", "stop:nomatch" },
    { "LF 20 sp, hand over", "stop:nomatch" },
    { "LF 20 sp hand", "stop:nomatch" },
    { "LF 20 sp head", "stop:nomatch" },
  })
end

-- The British spelling asks for the same enchants.
local function testBritishSpelling()
  expectRows(open(), {
    { "LF 9 defence bracer", enchant(5) },
    { "LF 60 armour cloak", enchant(11) },
    { "LF cloak 60 armour, back in 5", enchant(11) },
    { "LF greater defence cloak", enchant(11) },
    { "LF greater defence cloak back in 5", enchant(11) },
    { "LF enchanter 70 armour cloak", "stop:cannotMake" },
    { "LF defence tank", "stop:nomatch" },
    { "LF armour, back in 5", "stop:nomatch" },
  })
end

-- "&" and a "/" that stands apart open an amount as "and" does; "1/16" is no 16.
local function testSignBeforeAmount()
  expectRows(open(), {
    { "LF arcanite rod & 16 sp bracer", enchant(1) },
    { "LF arcanite rod &16sp bracer", enchant(1) },
    { "LF arcanite rod / 16 sp bracer", enchant(1) },
    { "LF arcanite rod and 16 sp bracer", enchant(1) },
    { "LF 1/16 sp bracer", GEAR },
    { "LF arcanite rod & 20 sp, gloves", GEAR },
  })
end

-- A count or a price glued to the last word is read as if it stood apart, once nothing else matched.
local function testGluedAmounts()
  local ns = open()
  expectRows(ns, {
    { "LF 16sp bracerx2", enchant(1) },
    { "LF 16 sp bracers5g", enchant(1) },
    { "LF 16sp bracerx2, back in 5", enchant(1) },
    { "LF 16sp bracerx2 back in 5", enchant(1) },
    { "WTB Crusader Weaponx3, 4g, your mats", enchant(20) },
    { "LF bracersx10", GEAR },
    { "LF bagx2", "item:35" },
    { "LF bag10g", "item:35" },
    { "LF tailor5g", GEAR },
    { "WTB sleeping bagx2", "stop:nomatch" },
    { "WTB silk clothx20", "stop:nomatch" },
    { "WTB portalx2", "stop:nomatch" },
    { "LF handx2", "stop:nomatch" },
    { "LF bagsale2", "stop:nomatch" },
    { "LF bag16", "stop:nomatch" }, -- a number alone is no count and no price
  })
end

-- A lead for a profession does not end the reading: the same line without its counts may name a recipe. When it
-- does not, the lead of the uncut line stays, with its reasons.
local function testGluedAmountsBesideLead()
  local ns = open()
  expectRows(ns, {
    { "LF crusader weaponx2 and bracers", enchant(20) },
    { "LF enchanter crusader weaponx2", enchant(20) },
    { "LF enchanter 9 def bracerx2", enchant(5) },
    { "LF gloves holy powerx3", enchant(25) },
    { "LF Gloves - Holy Powerx3", enchant(25) },
    { "LF cloak 5 agix2", enchant(23) },
    { "LF bracers, crusader weaponx2, back in 5", enchant(20) },
    { "LF bracers, crusader weaponx2 back in 5", enchant(20) },
    { "LF enchanter back in 2h agility cloakx2", enchant(23) }, -- a time stays hidden on the second reading too
    { "LF tailor woven drapex2", "item:33" },
    { "LF robe and glovesx2", GEAR },
    { "LF enchanter bracersx2", BARE },
  })
  -- A longer line is not read three times.
  expect(ns, "LF gloves holy powerx3" .. string.rep(" pls", 10), enchant(25))
  expect(ns, "LF gloves holy powerx3" .. string.rep(" pls", 11), GEAR)
  local result = expect(ns, "LF robe and glovesx2", GEAR)
  Assert.equal(Fixture.why(result), "lf+robe", "the reasons of the uncut line")
end

-- "Back" is the cloak only behind an amount and "on", "to" or "for": it is an everyday word far more often.
local function testBack()
  expectRows(open(), {
    { "WTB +5 agi to back", enchant(23) },
    { "LF 5 agi on back", enchant(23) },
    { "LF 60 armor for back, tip 5g", enchant(11) },
    { "LF agi +5 to back pls", enchant(23) },
    { "WTB +15 agi to back", enchant(23) }, -- the best known one, as for "cloak"
    { "LF 5 agi, on back", "stop:nomatch" },
    { "LF 5 agi on, back soon", "stop:nomatch" },
    { "LF 5 agi back", "stop:nomatch" },
    { "need 5 agi for back in 10", "stop:nomatch" },
    { "LF 9 def bracer, on back later", enchant(5) },
    { "LF 60 armor back", "stop:nomatch" },
    { "LF agi on back", "stop:nomatch" }, -- no amount
    { "LF someone, on back", "stop:nomatch" },
    { "LF 5 str to back", "stop:nomatch" }, -- no enchant puts strength on a cloak
    { "LF 5 agi to my back", enchant(23) },
    { "LF 5 agi on my back", enchant(23) },
    { "LF 5 agi to the back", enchant(23) },
    { "LF 5 agi enchant to back", enchant(23) },
    { "LF 5 agi enchant to my back, tip 5g", enchant(23) },
    { "LF 5 agi, on my back in 5", "stop:nomatch" },
    { "LF 5 agi on my back in 5", "stop:nomatch" },
    { "LF 5 agi to my, back soon", "stop:nomatch" },
    { "LF 5 agi on. my back soon", "stop:nomatch" },
    { "LF 5 agi my back", "stop:nomatch" },
    { "LF 5 agi, enchant to my back", BARE },
    { "LF 9 def bracer, on my way back", enchant(5) },
  })
end

-- A weapon kind names the slot of a known amount behind a linking word or beside an enchanting word.
local function testWeaponKindAsSlot()
  local ns = open(function(crafter)
    for id in pairs(SWORDS) do
      crafter.recipes[id] = { name = "Old Blade " .. id, prof = Fixture.BS, item = id }
    end
    crafter.professions[Fixture.BS] = crafter.professions[TAILOR]
  end)
  local SMITH = "profession:" .. Fixture.BS
  expectRows(ns, {
    { "LF 65sp on staff", enchant(8) },
    { "LF 65 sp to my staff, back in 5", enchant(8) },
    { "LF 65 sp to my staff back in 5", enchant(8) },
    { "LF 25 agi for polearm", enchant(22) },
    { "LF 15 agi on sword", enchant(21) },
    { "LF 15 agi on my daggers", enchant(21) },
    { "LF 65 sp enchant staff", enchant(8) },
    { "LF enchanter 65 sp staff", enchant(8) },
    { "LF enchanter staff 65 sp", enchant(8) },
    { "WTB 65 sp sword", SMITH },
    { "WTB sword 15 agi", SMITH },
    { "LF 15 agi, on sword", SMITH },
    { "LF 30 sp on sword", SMITH }, -- nobody knows it, so the smith may be meant
    { "LF 14 agi on sword", SMITH },
    { "LF 25 agi on dagger", "stop:nomatch" }, -- a two-hander's enchant
    { "LF sword for my alt", SMITH },
  })
end

-- "20 holy dmg on gloves": the damage of one school, only where a known enchant gives exactly that.
local function testSchoolDamage()
  local ns = open()
  expectRows(ns, {
    { "LF 20 fire gloves", enchant(24) },
    { "LF 20 fire damage gloves", enchant(24) },
    { "LF 20 holy dmg on gloves", enchant(25) },
    { "LF +20 holy to my gloves, back in 5", enchant(25) },
    { "LF +20 holy to my gloves back in 5", enchant(25) },
    { "LF gloves 20 fire dmg", enchant(24) },
    { "LF gloves with 20 fire", GEAR },
    { "LF gloves 20 holy res", GEAR },
    { "LF gloves 20 fire res", GEAR },
    { "LF 20 fire res gloves", GEAR },
    { "LF 12 fire res cloak", enchant(14) },
    { "LF 19 fire gloves", GEAR },
    { "LF 20 fire, gloves", GEAR },
    { "LF 1/20 fire gloves", GEAR },
    { "LF lvl 20 fire gloves", GEAR },
    { "LF 20 fire cloak", GEAR },
    { "LF tailor 20 fire gloves", GEAR },
    { "LF 20 fire gloves and bag", enchant(24) },
  })
end

-- A crafter who has no Enchanting: the line asks for no bracer either.
local function testNoEnchanter()
  local ns = openWithoutEnchanter()
  expect(ns, "LF 16sp bracer", "stop:nomatch")
  expect(ns, "LF bracer", GEAR)
end

-- Off Forever nothing changes.
local function testOtherFlavors()
  for _, flavor in ipairs({ "retail", "era" }) do
    local ns = Fixture.load(flavor)
    local index = Fixture.index(ns)
    ns.Matcher.SetIndex(index)
    Assert.falsy(index.readsAmounts, flavor)
    Assert.equal(ns.EnchantAsk.Find(index, 0), nil)
    expect(ns, "LF 20 sp boots", "item:green iron boots")
  end
end

return function()
  testKnownAmount()
  testExactFirst()
  testShortNameInAsk()
  testRefusedRank()
  testProfessionWordsOff()
  testSecondWant()
  testBareStatBesideGear()
  testBareArmor()
  testUnknownAmounts()
  testSecondEnchant()
  testOwnPiece()
  testSlotList()
  testOwnBag()
  testDeflection()
  testWeaponKinds()
  testLevels()
  testMissingWeaponText()
  testUnknown()
  testGear()
  testBreaksAndEverydayWords()
  testBritishSpelling()
  testSignBeforeAmount()
  testGluedAmounts()
  testGluedAmountsBesideLead()
  testBack()
  testWeaponKindAsSlot()
  testSchoolDamage()
  testNoEnchanter()
  testOtherFlavors()
  Wow.reset()
end
