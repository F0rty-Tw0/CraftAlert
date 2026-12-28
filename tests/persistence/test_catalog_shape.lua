local Assert = require("tests.helpers.assert")
local Fresh = require("tests.helpers.fresh")

local BS, ENCH, LW, TAILOR, ALCHEMY = 164, 333, 165, 197, 171

local function fix(catalog, keepUnknown)
  return Fresh.require("Persistence.CatalogShape").Fix(catalog, keepUnknown)
end

local function good()
  return { [ENCH] = { build = "70450", names = { [2] = "Enchant Weapon - Crusader" }, texts = { [2] = "Permanently enchant a weapon." } } }
end

local function testGoodListIsUntouched()
  local catalog = good()
  Assert.equal(fix(catalog), catalog, "repaired in place")
  Assert.same(catalog, good())
end

-- The output items came later than the names, so a list without them is good.
local function testItems()
  local catalog = good()
  catalog[ENCH].items = { [2] = 16054, [3] = "16055", [4] = 0, [5] = -1, x = 7 }
  Assert.same(fix(catalog)[ENCH].items, { [2] = 16054 })
  catalog[ENCH].items = "junk"
  Assert.same(fix(catalog), good())
end

local function testNoTableIsNil()
  for _, value in ipairs({ "junk", 5, true, {} }) do
    Assert.equal(fix(value), nil)
  end
  Assert.equal(fix(nil), nil, "absent until the first save")
end

local function testWrongListsAndRowsGo()
  local fixed = fix({
    [ENCH] = {
      build = "70450",
      names = { [2] = "Enchant Weapon - Crusader", [3] = 7, [4] = "", text = "Text key" },
      texts = { [2] = "Permanently enchant a weapon.", [3] = false, [4] = "", text = "Text key" },
      junk = 1,
    },
    [BS] = { build = 70450, names = { [1] = "Belt" }, texts = {} }, -- the build is no string
    [LW] = { build = "70450", names = "junk", texts = {} },
    [TAILOR] = { build = "70450", names = { [9] = "Robe" }, texts = "junk" },
    [ALCHEMY] = 7,
    tailoring = { build = "70450", names = { [9] = "Robe" }, texts = {} }, -- Forever keys are skill-line IDs
  })
  local expected = good()
  expected[TAILOR] = { build = "70450", names = { [9] = "Robe" }, texts = {} }
  Assert.same(fixed, expected)
  Assert.equal(fix({ [BS] = "junk" }), nil, "no list left")
end

local function testNewerSchemaKeepsUnknownFields()
  local catalog = good()
  catalog[ENCH].future = { a = 1 }
  Assert.same(fix(catalog, true)[ENCH].future, { a = 1 })
end

return function()
  testGoodListIsUntouched()
  testItems()
  testNoTableIsNil()
  testWrongListsAndRowsGo()
  testNewerSchemaKeepsUnknownFields()
end
