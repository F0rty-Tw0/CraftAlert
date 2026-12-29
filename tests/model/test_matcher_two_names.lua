local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- Two recipes asked for by name in one line, their names of one length: no recipe fits the slot words of both,
-- so step 4.4 finds none, and the names alone make it a lead for a profession.
local BS, TAILOR, ENCH = Fixture.BS, Fixture.TAILOR, Fixture.ENCH
local LEAD = "profession:" .. TAILOR
local expect = Fixture.expect
local MAGE = "Player-1-M"

-- itemID -> equipLoc, classID, subclassID
local items = {
  [1] = { "INVTYPE_FEET", 4, 1 },
  [2] = { "INVTYPE_HAND", 4, 1 },
  [3] = { "INVTYPE_CLOAK", 4, 1 },
  [4] = { "INVTYPE_HAND", 4, 1 },
  [5] = { "INVTYPE_ROBE", 4, 1 },
  [6] = { "INVTYPE_BODY", 4, 0 },
  [7] = { "INVTYPE_BAG", 1, 0 },
  [8] = { "INVTYPE_BAG", 1, 0 },
  [9] = { "INVTYPE_HEAD", 4, 4 },
  [13] = { "INVTYPE_CLOAK", 4, 1 },
  [14] = { "INVTYPE_WAIST", 4, 1 },
  [15] = { "INVTYPE_WAIST", 4, 4 },
}

local function load()
  local ns = Fixture.load()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = items[itemID]
      return itemID, "type", "subtype", item[1], 0, item[2], item[3]
    end,
  })
  Fixture.stubClasses({ [MAGE] = "MAGE" })
  local db = ns.Defaults.Db()
  db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, {
    [1] = { item = 1, name = "Runecloth Boots", prof = TAILOR },
    [2] = { item = 2, name = "Runecloth Gloves", prof = TAILOR },
    [3] = { item = 3, name = "Icy Cloak", prof = TAILOR },
    [4] = { item = 4, name = "Stormcloth Gloves", prof = TAILOR },
    [5] = { item = 5, name = "White Linen Robe", prof = TAILOR },
    [6] = { item = 6, name = "White Linen Shirt", prof = TAILOR, muted = true },
    [7] = { item = 7, name = "Small Reagent Bag", prof = TAILOR },
    [8] = { item = 8, name = "Big Reagent Bag", prof = TAILOR },
    [13] = { item = 13, name = "Icy Drape", prof = TAILOR },
    [14] = { item = 14, name = "Stormcloth Belt", prof = TAILOR },
  })
  db.characters["Smith-Realm"] = Fixture.character({ BS }, {
    [9] = { item = 9, name = "Thorium Helm", prof = BS },
    [15] = { item = 15, name = "Thorium Belt", prof = BS },
  })
  db.characters["Ench-Realm"] = Fixture.character({ ENCH }, {
    [11] = { name = "Enchant Boots - Minor Speed", prof = ENCH },
    [12] = { name = "Enchant Boots - Minor Stamina", prof = ENCH },
    [16] = { name = "Enchant Bracer - Minor Speed", prof = ENCH },
  })
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  return ns
end

local function expectAll(ns, outcome, lines)
  for _, line in ipairs(lines) do
    expect(ns, line, outcome)
  end
end

local function testTwoNames()
  local ns = load()
  local result = assert(expect(ns, "LF Runecloth Boots and Runecloth Gloves", LEAD))
  Assert.equal(Fixture.why(result), "lf+runecloth boots+runecloth gloves")
  Assert.equal(result.entryCount, 2, "both recipes")
  expectAll(ns, LEAD, {
    "WTB runecloth boots, runecloth gloves",
    "WTB [Runecloth Boots] [Runecloth Gloves]",
    "LF Icy Cloak and Stormcloth Gloves",
    "LF icy cloak & stormcloth gloves",
    "LF runecloth bootsx1 and runecloth glovesx1",
    "LF runecloth boots, runecloth gloves, icy cloak",
    "LF Runecloth Boots and Reagent Bag", -- a short name of two recipes
    -- Everyday words beside the names are no pieces.
    "LF runecloth boots and runecloth gloves, back in 5",
    "LF runecloth boots and runecloth gloves back in 5",
    "LF icy cloak, hand over mats, stormcloth gloves",
    "LF icy cloak and stormcloth gloves, ring me",
  })
  expect(ns, "LF icy cloak and stormcloth gloves", LEAD, "no class has a piece that is both", MAGE)
end

-- One alert per line: with crafters of two professions it names one of the two.
local function testTwoProfessions()
  local ns = load()
  expectAll(ns, "profession:" .. ENCH, { "LF minor speed boots and icy cloak", "LF icy cloak and minor speed boots" })
  expectAll(ns, "profession:" .. BS, { "LF thorium helm and icy cloak" })
  expectAll(ns, LEAD, { "LF thorium helm, icy cloak and runecloth boots" })
end

local function testKeptOutcomes()
  local ns = load()
  -- One name, or one name and a slot.
  expect(ns, "LF runecloth boots", "item:1")
  expect(ns, "LF Runecloth Gloves and Boots", "item:2")
  -- A muted recipe is no want of ours: the other name counts alone, and two muted ones are nobody's.
  expect(ns, "LF white linen shirt and runecloth boots", "item:1")
  expect(ns, "LF white linen shirt", "stop:nomatch")
  -- The line names the crafter.
  expect(ns, "LF enchanter for my runecloth boots and runecloth gloves", "profession:" .. ENCH)
  expect(ns, "LF tailor icy cloak and stormcloth gloves", LEAD)
  -- A crafter's ad.
  expect(ns, "selling runecloth boots and runecloth gloves, need gold", "stop:blocker")
end

return function()
  testTwoNames()
  testTwoProfessions()
  testKeptOutcomes()
  Wow.reset()
end
