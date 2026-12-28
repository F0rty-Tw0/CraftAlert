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

-- → ns, index. change(crafter, db) edits the saved data before the build.
local function open(change)
  local ns, db = Book.load(ROWS)
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = ITEMS[itemID]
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

-- A crafter who has no Enchanting: the line asks for no bracer either.
local function testNoEnchanter()
  local ns = open(function(crafter)
    crafter.professions[ENCH] = nil
    for id = 1, 20 do
      crafter.recipes[id] = nil
    end
  end)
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
  testUnknown()
  testGear()
  testBreaksAndEverydayWords()
  testNoEnchanter()
  testOtherFlavors()
  Wow.reset()
end
