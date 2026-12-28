local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- A count or a price written against a word ("enchantx2", "cloak5g"): the line is read once more without it.
local TAILOR, ENCH = Fixture.TAILOR, Fixture.ENCH
local GEAR, LEAD = "profession:" .. TAILOR, "profession:" .. ENCH
local expect = Fixture.expect

-- itemID -> equipLoc, classID, subclassID
local items = {
  [1] = { "INVTYPE_HAND", 4, 1 },
  [2] = { "INVTYPE_CLOAK", 4, 1 },
  [3] = { "INVTYPE_HAND", 4, 1 },
  [4] = { "INVTYPE_WRIST", 4, 1 },
  [5] = { "INVTYPE_WRIST", 4, 1 },
  [6] = { "INVTYPE_FEET", 4, 1 },
  [7] = { "INVTYPE_ROBE", 4, 1 },
  [8] = { "INVTYPE_BODY", 4, 0 },
  [9] = { "INVTYPE_FEET", 4, 1 },
  [10] = { "INVTYPE_CLOAK", 4, 1 },
  [12] = { "INVTYPE_BODY", 4, 0 },
  [13] = { "INVTYPE_CHEST", 4, 1 },
  [14] = { "INVTYPE_CLOAK", 4, 1 },
}

local function load()
  local ns = Fixture.load()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = items[itemID]
      return itemID, "type", "subtype", item[1], 0, item[2], item[3]
    end,
  })
  local db = ns.Defaults.Db()
  db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, {
    [1] = { item = 1, name = "Heavy Woolen Gloves", prof = TAILOR },
    [2] = { item = 2, name = "Heavy Woolen Cloak", prof = TAILOR },
    [3] = { item = 3, name = "Runecloth Gloves", prof = TAILOR },
    [4] = { item = 4, name = "Runecloth Bracers", prof = TAILOR },
    [5] = { item = 5, name = "Silk Bracers", prof = TAILOR },
    [6] = { item = 6, name = "Runecloth Boots", prof = TAILOR },
    [7] = { item = 7, name = "White Linen Robe", prof = TAILOR },
    [8] = { item = 8, name = "White Linen Shirt", prof = TAILOR, muted = true },
    [9] = { item = 9, name = "Silk Boots", prof = TAILOR },
    [10] = { item = 10, name = "Runecloth Cloak", prof = TAILOR },
    [12] = { item = 12, name = "Blue Linen Shirt", prof = TAILOR, muted = true },
    [13] = { item = 13, name = "Blue Linen Vest", prof = TAILOR },
    [14] = { item = 14, name = "Blue Linen Cloak", prof = TAILOR },
  })
  db.characters["Ench-Realm"] = Fixture.character({ ENCH }, {
    [11] = { name = "Enchant Bracer - Lesser Deflection", prof = ENCH },
  })
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  return ns
end

local function expectAll(ns, outcome, lines)
  for _, line in ipairs(lines) do
    expect(ns, line, outcome)
  end
end

-- The count hides the word that names the crafter, so the slot word alone would send the line to the tailor.
local function testCrafterWord()
  local ns = load()
  expectAll(ns, LEAD, {
    "LF gloves enchantx2",
    "WTB boots enchant5g",
    "LF bracer enchant5g",
    "LF enchantsx3: boots, gloves, cloak",
    "LF enchanter10g tip gloves",
    "LF gloves enchantx2, back in 5",
    "LF gloves enchantx2 back in 5",
  })
  expectAll(ns, GEAR, {
    "LF tailor5g gloves",
    "LF tailorx1 for bracers",
    "LF tailorx1 for bracers enchantx1",
    "LF glovesx2 and boots",
    "LF glovesx2 and boots, back in 5",
    "LF glovesx2 and boots back in 5",
  })
  local result = assert(expect(ns, "LF gloves and bracerx2", GEAR))
  Assert.equal(Fixture.why(result), "lf+gloves", "the line as it was written")
end

-- The first part of the name and another slot word point to a second recipe; the count hid the one asked for.
local function testOtherRecipe()
  local ns = load()
  expectAll(ns, "item:2", {
    "WTB heavy woolen cloakx2, hand over the mats",
    "WTB heavy woolen cloakx2 back in 5",
    "WTB heavy woolen cloakx2, back in 5",
    "LF heavy woolen cloak5g and gloves",
    "LF heavy woolen cloak and glovesx2",
  })
  expectAll(ns, "item:1", { "LF heavy woolen glovesx2 and cloak", "LF heavy woolen gloves and cloakx2" })
  -- A longer line is not read three times: it keeps the recipe of the first reading.
  expect(ns, "LF heavy woolen cloakx2 and gloves" .. string.rep(" pls", 6), "item:2")
  expect(ns, "LF heavy woolen cloakx2 and gloves" .. string.rep(" pls", 7), "item:1")
  -- Without the count only the crafter is known: the recipe named before stays.
  expect(ns, "LF enchanter lesser deflection for tipsx2", "item:enchant bracer - lesser deflection")
end

-- A muted recipe stays silent with a count as well; what else the line asks for still counts.
local function testMutedRecipe()
  local ns = load()
  expectAll(ns, "stop:nomatch", {
    "LF white linen shirt",
    "LF white linen shirtx2",
    "LF white linen shirt5g, back in 5",
    "LF white linen shirtx2 back in 5",
    -- "Blue linen" alone fits two other recipes.
    "need blue linen shirt",
    "need blue linen shirtx3",
    "LF blue linen shirt5g",
    "LF blue linen shirt5g, back in 5",
    "LF blue linen shirtx3 back in 5",
  })
  expect(ns, "LF white linen shirtx2 and white linen robe", "item:7")
  expect(ns, "LF white linen shirtx2 and silk boots", "item:9")
  expect(ns, "LF white linen shirtx2 and bracers", GEAR)
  expect(ns, "LF tailor white linen shirtx2", GEAR)
  expect(ns, "LF enchanter for white linen shirtx2", LEAD)
  expect(ns, "LF tailor blue linen shirtx3", GEAR)
  expect(ns, "need blue linen shirtx3 and gloves", GEAR)
  expect(ns, "LF blue linen shirtx3 and blue linen vestx2", "item:13")
end

return function()
  testCrafterWord()
  testOtherRecipe()
  testMutedRecipe()
  Wow.reset()
end
