local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "LF enchantment on bracer" asks the enchanter; "bag of enchantment" and "enchantment bag" ask the tailor.
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR
local LEAD, BAGS, BIG_BAG = "profession:" .. ENCH, "profession:" .. TAILOR, "item:1001"
local expect = Fixture.expect

local function load(noTailor, change)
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
    [13] = { name = "Enchant Boots - Minor Speed", prof = ENCH },
    [14] = { name = "Enchant Bracer - Lesser Deflection", prof = ENCH },
  })
  local bags = {
    [1] = { item = 1001, name = "Big Bag of Enchantment", prof = TAILOR },
    [2] = { item = 1002, name = "Netherweave Bag", prof = TAILOR },
    [3] = { item = 1003, name = "Runed Silk Sack", prof = TAILOR },
  }
  if change then
    change(bags)
  end
  db.characters[noTailor and "Off-Realm" or "Tai-Realm"] = Fixture.character({ TAILOR }, bags)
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
    { "LF my enchantment on bracers", LEAD },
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

-- The word goes with the bag, so it names no enchanter, and "enchantment bag" is the short name of the Big Bag
-- of Enchantment when somebody here makes it.
local function testBags()
  expectRows(load(), {
    { "LF big bag of enchantment", BIG_BAG },
    { "WTB big bag of enchantment 10g", BIG_BAG },
    { "WTB bag of enchantment", BIG_BAG },
    { "WTB bags of enchantment", BIG_BAG },
    { "WTB enchantment bag", BIG_BAG },
    { "enchantment bag wtb", BIG_BAG },
    { "WTB 2 enchantment bags", BIG_BAG },
    { "WTB enchantment bagx2", BIG_BAG },
    { "WTB bag of enchantmentx2", BIG_BAG },
    { "LF enchantment-bag", BIG_BAG },
    { "WTB big enchantment bag", BIG_BAG },
    { "LF 16 slot bag of enchantment", BIG_BAG },
    { "LF bag of enchantments", BIG_BAG },
    { "WTB bag of the enchantment", BIG_BAG },
    { "WTB bag for enchantments", BIG_BAG },
    { "WTB bag for enchantments pst", BIG_BAG },
    { "WTB bag for enchantments 10g", BIG_BAG },
    { "WTB bag for my enchantments, back in 5", BIG_BAG },
    -- What the customer brings, or how many, ends the wish as well.
    { "WTB bag for enchantment have mats", BIG_BAG },
    { "LF bag for enchantment i have mats", BIG_BAG },
    { "LF bag for enchantment i have all the mats pst", BIG_BAG },
    { "LF bag for enchantment with my mats", BIG_BAG },
    { "LF bag for enchantment got own mats, back in 5", BIG_BAG },
    { "LF bag for enchantment have mats back in 5", BIG_BAG },
    { "LF bag for enchantment x2", BIG_BAG },
    { "LF bag for enchantment stuff", BIG_BAG },
    { "LF enchantment bag, back in 5", BIG_BAG },
    { "LF enchantment bag back in 5", BIG_BAG },
    { "LF tailor for enchantment bag", BIG_BAG },
    -- The materials are the customer's, not part of the bag's name.
    { "WTB bag of enchantment, mats ready", BIG_BAG },
    { "LF bag of enchantment (reagents ready)", BIG_BAG },
    { "LF bag of enchantment - mats ready", BIG_BAG },
    { "LF tailor, have mats for enchantment bag", BIG_BAG },
    { "have mats for enchantment bag LF tailor", BIG_BAG },
    { "LF fiery weapon and enchantment bag", "item:enchant weapon - fiery weapon" },
    { "LF minor speed, lesser deflection and enchantment bag", "item:enchant boots - minor speed" }, -- the enchants come first
    -- A bag for the materials of the job may be any reagent bag.
    { "LF enchantment reagent bag", BAGS },
    { "WTB reagent bag enchantment", BAGS },
    { "WTB enchantment mats bag", BAGS },
    { "LF bag for enchantment mats", BAGS },
    { "LF bag for enchantment materials, back in 5", BAGS },
    { "WTB bag of enchantment mats", BAGS },
    { "LF runed silk or enchantment bag", "item:1003" }, -- two names read before the bag is
    { "LF enchantment, bag", LEAD }, -- two thoughts
    { "LF bag. of enchantment", LEAD },
    { "LF bag. for enchantment", LEAD },
    { "LF bag, enchantment mats", LEAD },
    { "LF enchantment mats, bag", LEAD },
    -- The enchantment is wanted for something else, or for the bag's owner.
    { "LF bag for enchantment on bracers", LEAD },
    { "WTB enchantment for bag", LEAD },
    { "LF enchantment for my bag", LEAD },
    { "WTB bag and enchantment on bracer", LEAD },
    { "LF bag for enchantment back in 5", LEAD },
    { "LF bag for enchantment i need crusader", LEAD },
    { "LF bag for enchantment with crusader", LEAD },
    { "LF bag for enchantment i am at bank", LEAD },
    { "LF bag for enchantment i have, mats", LEAD },
    { "LF bag for my enchantment alt", BAGS },
    -- The line names the crafter.
    { "LF enchanter for my enchantment bag", LEAD },
  })
end

-- "Enchanting bag" is the everyday name for a bag that holds the enchanter's materials: any such bag may do.
local function testEnchantingBag()
  expectRows(load(), {
    { "WTB enchanting bag", BAGS },
    { "WTB enchanting bags", BAGS },
    { "WTB enchanting bagx2", BAGS },
    { "WTB big enchanting bag", BAGS },
    { "LF enchanting bag 16 slot", BAGS },
    { "LF enchanting bag have mats", BAGS },
    { "LF enchanting bag, back in 5", BAGS },
    { "LF enchanting bag back in 5", BAGS },
    { "LF enchanting mats bag", BAGS },
    { "WTB bag for enchanting mats", BAGS },
    { "WTB bag for enchanting", BAGS },
    { "LF bag for enchanting stuff", BAGS },
    { "LF bag for my enchanting stuff", BAGS },
    { "LF bag for enchanting supplies", BAGS },
    { "LF bag for enchanting supplies, back in 5", BAGS },
    { "LF bag for enchanting supplies back in 5", BAGS },
    { "LF bag of enchanting", BAGS },
    { "LF tailor for enchanting bag", BAGS },
    -- The work is wanted, with a bag beside it.
    { "LF enchanting", LEAD },
    { "LF enchanting, bag", LEAD },
    { "LF bag enchanting", LEAD },
    { "LF enchanting for bag", LEAD },
    { "LF enchanting on bracers", LEAD },
    { "LF enchanting bracers and bag", LEAD },
    { "LF bag for enchanting on bracers", LEAD },
    { "LF bag for enchanting back in 5", LEAD },
    { "LF enchanter for enchanting bag", LEAD },
    { "LF someone enchanting, have bag of mats", LEAD },
    { "LF enchanting stuff", LEAD },
    { "LF enchanting stuff bag", LEAD },
    { "LF bag, enchanting stuff too", LEAD },
    { "LF bag for enchanting my weapon", LEAD },
    { "LF bag for enchanting 2 bracers", LEAD },
    { "LF enchanter, have bag of stuff for enchanting", LEAD },
  })
end

-- Beside another piece of gear the bag is a want of its own.
local function testBagBesideGear()
  expectRows(load(), {
    { "LF robe and enchantment bag", BIG_BAG },
    { "LF bracers and enchantment bag", BIG_BAG },
    { "LF robe, enchantment bag", BIG_BAG },
  })
  -- No recipe is both, whatever the sender wears, but the bag is still asked for.
  local ns = load()
  Fixture.stubClasses({ ["Player-1-W"] = "WARRIOR" })
  for _, line in ipairs({
    "LF enchanting bag and robe",
    "LF enchanting bags and gloves",
    "LF plate gloves and enchanting bag",
    "LF gloves, enchanting bag, back in 5",
    "LF gloves, enchanting bag back in 5",
  }) do
    expect(ns, line, BAGS, nil, "Player-1-W")
    expect(ns, line, BAGS)
  end
  -- So it is beside a crafter who is not here. One who is here answers first.
  for _, line in ipairs({
    "LF alchemist and enchanting bag",
    "LF alchemist and enchantment bag",
    "LF blacksmith, also need an enchanting bag",
    "LF alch for flasks, also enchanting bag, back in 5",
    "LF alch for flasks, also enchanting bag back in 5",
    "LF alchemist and runecloth bag for enchanting",
    "LF blacksmith for plate gloves and enchanting bag",
  }) do
    expect(ns, line, BAGS)
  end
  expect(ns, "LF alchemist, enchanter and enchanting bag", LEAD)
  expect(ns, "LF alchemist and bag", "stop:nomatch") -- the bag's name says nothing of its own
  local result = expect(ns, "LF alchemist for flask, WTB enchanting bag", BAGS)
  Assert.equal(Fixture.why(result), "lf+bag")
  expect(load(true), "LF alchemist and enchanting bag", "stop:nomatch")
  expect(load(true), "LF enchanting bag and robe", "stop:nomatch") -- no tailor here
end

-- Nobody makes that one: any bag may do.
local function testOtherBags()
  local ns = load(nil, function(recipes)
    recipes[1] = { item = 1004, name = "Woven Sack", prof = TAILOR }
  end)
  expectRows(ns, { { "WTB enchantment bag", BAGS }, { "WTB bag for enchantments", BAGS } })
end

-- With no tailor here, a wish for the bag is nobody's: it must not reach the enchanter.
local function testNoTailor()
  expectRows(load(true), {
    { "WTB enchantment bag", "stop:nomatch" },
    { "WTB bag of enchantment", "stop:nomatch" },
    { "WTB enchanting bag", "stop:nomatch" },
    { "LF enchantment on bracer", LEAD },
  })
end

return function()
  testAsksForEnchant()
  testBags()
  testEnchantingBag()
  testBagBesideGear()
  testOtherBags()
  testNoTailor()
  Wow.reset()
end
