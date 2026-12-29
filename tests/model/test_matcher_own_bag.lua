local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- The customer's own bags ("mats in my bags", "my bags are full") are no wanted piece: the line goes to who makes
-- the rest of it, on every flavor.
local BS, LW, TAILOR, ENCH = Fixture.BS, Fixture.LW, Fixture.TAILOR, Fixture.ENCH
local character, expect = Fixture.character, Fixture.expect

local WARRIOR = "Player-1-W"

-- plate: belt and helm. leather: helm. cloth: robe, a cloak and two bags.
local function load(flavor)
  local ns = Fixture.load(flavor)
  Fixture.items[611] = { "INVTYPE_ROBE", 4, 1 }
  Fixture.items[613], Fixture.items[614] = { "INVTYPE_BAG", 1, 0 }, { "INVTYPE_BAG", 1, 0 }
  Fixture.itemIndex(ns, function(db)
    db.characters["Smith-Realm"].recipes = {
      [1] = { item = 501, name = "Thick Girth", prof = BS },
      [2] = { item = 504, name = "Radiant Crown", prof = BS },
    }
    db.characters["Alt-Realm"] = nil
    db.characters["Lw-Realm"] = character({ LW }, { [3] = { item = 702, name = "Hidemaw Cowl", prof = LW } })
    db.characters["Tai-Realm"] = character({ TAILOR }, {
      [4] = { item = 611, name = "Silk Gown", prof = TAILOR },
      [5] = { item = 606, name = "Silk Drape", prof = TAILOR },
      [6] = { item = 613, name = "Silk Pack", prof = TAILOR },
      [7] = { item = 614, name = "Spun Satchel", prof = TAILOR },
    })
    db.characters["Ench-Realm"] = character({ ENCH }, { [8] = { name = "Enchant Boots - Swiftness", prof = ENCH } })
  end)
  Fixture.stubClasses({ [WARRIOR] = "WARRIOR" })
  return ns
end

local function testOwn(ns)
  for _, talk in ipairs({
    "have the mats in my bags",
    "mats in my bags",
    "mats in bags",
    "mats in bag",
    "mats are in the bag",
    "got everything in my bag",
    "mats ready in bags, back in 5",
    "mats ready in bags back in 5",
    "my bags are full",
    "my bag is full",
    "bags full of mats",
    "bags of gold for tip",
    "bag of gold for you",
    "will tip a bag",
    "mats in my linen bags",
  }) do
    for _, sep in ipairs({ ", ", " " }) do
      expect(ns, "LF plate helm" .. sep .. talk, "item:504")
      expect(ns, "WTB plate belt" .. sep .. talk, "item:501")
      expect(ns, "LF leather helm" .. sep .. talk, "item:702")
      expect(ns, "LF helm" .. sep .. talk, "item:504", nil, WARRIOR)
    end
  end
  expect(ns, "LF leather hood, mats in my bags", "item:702")
  local bare = Fixture.outcome(ns, "LF crafter", WARRIOR)
  expect(ns, "LF crafter, mats in my bags", bare, "still a bare line, which leads for the sender's armor", WARRIOR)
  expect(ns, "LF someone to talk to, my bags are full", "stop:nomatch")
end

local function testWanted(ns)
  for _, line in ipairs({
    "LF bags",
    "LF bags, mats in my bags",
    "LF robe and bag",
    "LF robe and bags, back in 5",
    "LF robe and bags back in 5",
    "LF bag and cloak",
    "LF plate helm and bags",
    "need my bags made",
    "craft me my bags, need two",
    "LF someone interested in bags",
    "LF someone skilled in bags",
    "LF someone in org for bags",
    "LF bags full mats",
    "LF bags of any kind",
    "LF someone for my bags",
  }) do
    expect(ns, line, "profession:" .. TAILOR)
  end
end

return function()
  for _, flavor in ipairs({ "retail", "era", "forever" }) do
    local ns = load(flavor)
    testOwn(ns)
    testWanted(ns)
  end
  Fixture.items[611], Fixture.items[613], Fixture.items[614] = nil, nil, nil
  Wow.reset()
end
