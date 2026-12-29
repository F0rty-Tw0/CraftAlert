local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "any sleeping bag service?" asks for a camp item, not for a tailor's bag.
local TAILOR = Fixture.TAILOR
local character, expect = Fixture.character, Fixture.expect

local function load(extra)
  local ns = Fixture.load()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      return itemID, "type", "subtype", "INVTYPE_BAG", 0, 1, 0
    end,
  })
  local db = ns.Defaults.Db()
  local recipes = {
    [1] = { item = 1001, name = "Mooncloth Bag", prof = TAILOR },
    [2] = { item = 1002, name = "Netherweave Bag", prof = TAILOR },
  }
  recipes[3] = extra
  db.characters["Tai-Realm"] = character({ TAILOR }, recipes)
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  return ns
end

return function()
  local ns = load()
  expect(ns, "any sleeping bag service?", "stop:nomatch")
  expect(ns, "is any sleeping bag summon service up?", "stop:nomatch")
  expect(ns, "WTB 2 sleeping bags", "stop:nomatch")
  expect(ns, "LF sleeping-bag", "stop:nomatch")
  expect(ns, "any mooncloth sleeping bag", "stop:nomatch", "no second word for a one-word alias")
  expect(ns, "LF bag", "profession:" .. TAILOR)
  expect(ns, "LF sleeping bag and a bag", "profession:" .. TAILOR, "another bag")
  expect(ns, "anyone not sleeping? bag needed", "profession:" .. TAILOR, "two thoughts")
  expect(ns, "anyone not sleeping, bag needed", "profession:" .. TAILOR, "two thoughts")
  expect(ns, "LF tailor for a sleeping bag", "profession:" .. TAILOR, "step 4.6")
  ns = load({ item = 1003, name = "Cozy Sleeping Bag", prof = TAILOR })
  expect(ns, "LF cozy sleeping bag", "item:1003", "a full name")
  expect(ns, "any sleeping bag service?", "item:1003", "its short name")
  Wow.reset()
end
