local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "LF enchantment on bracer" asks the enchanter; "bag of enchantment" and "enchantment bag" ask the tailor.
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR
local LEAD, BAGS = "profession:" .. ENCH, "profession:" .. TAILOR
local expect = Fixture.expect

local function load(noTailor)
  local ns = Fixture.load()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      return itemID, "type", "subtype", "INVTYPE_BAG", 0, 1, 0
    end,
  })
  local db = ns.Defaults.Db()
  db.characters["Ench-Realm"] = Fixture.character({ ENCH }, {
    [11] = { name = "Enchant Weapon - Fiery Weapon", prof = ENCH },
    [12] = { name = "Enchant Bracer - Greater Stamina", prof = ENCH },
  })
  db.characters[noTailor and "Off-Realm" or "Tai-Realm"] = Fixture.character({ TAILOR }, {
    [1] = { item = 1001, name = "Big Bag of Enchantment", prof = TAILOR },
    [2] = { item = 1002, name = "Netherweave Bag", prof = TAILOR },
    [3] = { item = 1003, name = "Runed Silk Sack", prof = TAILOR },
  })
  if noTailor then
    db.characters["Off-Realm"] = nil
  end
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  return ns
end

local function expectRows(ns, rows)
  for _, row in ipairs(rows) do
    expect(ns, row[1], row[2])
  end
end

local function testAsksForEnchant()
  expectRows(load(), {
    { "LF enchantment on bracer", LEAD },
    { "LF enchantment for my gloves", LEAD },
    { "need an enchantment on my boots", LEAD },
    { "LF enchantment", LEAD },
    { "any enchantments?", LEAD },
    { "LF enchantments pst", LEAD },
    { "LF stam enchantment on bracers", "item:enchant bracer - greater stamina" },
    { "LF fiery weapon enchantment", "item:enchant weapon - fiery weapon" },
    { "WTB fiery weapon for my enchantment alt", "item:enchant weapon - fiery weapon" },
    { "LF enchantment, back in 5", LEAD },
    { "LF enchantment back in 5", LEAD },
    { "LF enchantment, hand over mats", LEAD },
  })
end

-- The word goes with the bag, so it names no enchanter.
local function testBags()
  expectRows(load(), {
    { "LF big bag of enchantment", "item:1001" },
    { "WTB big bag of enchantment 10g", "item:1001" },
    { "WTB bag of enchantment", BAGS },
    { "WTB bags of enchantment", BAGS },
    { "WTB enchantment bag", BAGS },
    { "enchantment bag wtb", BAGS },
    { "WTB 2 enchantment bags", BAGS },
    { "LF enchantment-bag", BAGS },
    { "WTB big enchantment bag", BAGS },
    { "LF 16 slot bag of enchantment", BAGS },
    { "LF bag of enchantments", BAGS },
    { "LF enchantment bag, back in 5", BAGS },
    { "LF enchantment bag back in 5", BAGS },
    { "LF tailor for enchantment bag", BAGS },
    { "LF runed silk or enchantment bag", "item:1003" }, -- two names read before the bag is
    { "LF enchantment, bag", LEAD }, -- two thoughts
    { "LF bag. of enchantment", LEAD },
  })
end

-- With no tailor here, a wish for the bag is nobody's: it must not reach the enchanter.
local function testNoTailor()
  expectRows(load(true), {
    { "WTB enchantment bag", "stop:nomatch" },
    { "WTB bag of enchantment", "stop:nomatch" },
    { "LF enchantment on bracer", LEAD },
  })
end

return function()
  testAsksForEnchant()
  testBags()
  testNoTailor()
  Wow.reset()
end
