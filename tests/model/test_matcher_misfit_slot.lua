local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "WTB arcanite helm" asks a smith for a helm: a slot word right behind a short name is no second word for a
-- rod or an oil, nor for an enchant when no enchant goes on that slot ("speed belt").
local ENCH, BS, TAILOR = Fixture.ENCH, Fixture.BS, Fixture.TAILOR
local ROD, OIL, SMITH = "item:1", "item:2", "profession:" .. BS
local SPEED, RESISTANCE, HASTE = "item:enchant boots - speed", "item:enchant cloak - resistance", "item:enchant gloves - minor haste"
local character, expect = Fixture.character, Fixture.expect

-- itemID -> equip location, item class and subclass
local ITEMS = {
  [1] = { "", 7, 12 },
  [2] = { "", 0, 8 },
  [11] = { "INVTYPE_HEAD", 4, 4 },
  [12] = { "INVTYPE_HEAD", 4, 4 },
  [13] = { "INVTYPE_WAIST", 4, 4 },
  [14] = { "INVTYPE_WAIST", 4, 4 },
  [21] = { "INVTYPE_BAG", 1, 0 },
  [22] = { "INVTYPE_ROBE", 4, 1 },
}

local function load()
  local ns = Fixture.load()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = ITEMS[itemID]
      if item then
        return itemID, "type", "subtype", item[1], 0, item[2], item[3]
      end
    end,
  })
  local db = ns.Defaults.Db()
  db.characters["Ench-Realm"] = character({ ENCH }, {
    [101] = { item = 1, name = "Runed Arcanite Rod", prof = ENCH },
    [102] = { item = 2, name = "Brilliant Wizard Oil", prof = ENCH },
    [103] = { name = "Enchant Boots - Speed", prof = ENCH },
    [104] = { name = "Enchant Gloves - Minor Haste", prof = ENCH },
    [106] = { name = "Enchant Shield - Stamina", prof = ENCH },
    [105] = { name = "Enchant Cloak - Resistance", prof = ENCH },
  })
  db.characters["Smith-Realm"] = character({ BS }, {
    [111] = { item = 11, name = "Old Steel Dome", prof = BS },
    [112] = { item = 12, name = "New Steel Dome", prof = BS },
    [113] = { item = 13, name = "Old Steel Strap", prof = BS },
    [114] = { item = 14, name = "New Steel Strap", prof = BS },
  })
  db.characters["Tailor-Realm"] = character({ TAILOR }, {
    [121] = { item = 21, name = "Woven Sack", prof = TAILOR },
    [122] = { item = 22, name = "Woven Gown", prof = TAILOR },
  })
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  return ns
end

return function()
  local ns = load()
  for _, row in ipairs({
    { "WTB arcanite helm", SMITH },
    { "WTB arcanite helms", SMITH },
    { "LF arcanite-helm", SMITH },
    { "LF arcanite helm, back in 5", SMITH },
    { "LF arcanite helm back in 5", SMITH },
    { "LF aracnite helm", SMITH }, -- by typo
    { "LF arcanite bag", "item:21" },
    { "LF speed belt", SMITH },
    { "LF resistance helm", SMITH },
    { "LF speed bag", "item:21" },
    -- Another slot word in the line, one behind a break or an enchanting word still counts.
    { "LF arcanite helm for my cloak", ROD },
    { "WTB arcanite, helm", ROD },
    { "WTB speed, belt", SPEED },
    { "LF helm arcanite", ROD },
    { "LF enchanter arcanite helm", ROD },
    { "LF speed belt enchant", SPEED },
    { "LF speed belt and boots", SPEED },
    -- An enchant of its name goes on some slot, or oil on the weapon.
    { "WTB haste boots", HASTE },
    { "WTB resistance shield", RESISTANCE },
    { "WTB speed robe", SPEED },
    { "LF brilliant weapon oil for my cloak", OIL },
    { "LF arcanite rod", ROD },
    -- Everyday words, with and without punctuation.
    { "LF arcanite, back in 5", "stop:nomatch" },
    { "LF arcanite back", "stop:nomatch" },
    { "LF boots speed, head to org", SPEED },
    { "LF speed head to org, boots", SPEED },
  }) do
    expect(ns, row[1], row[2])
  end
  Wow.reset()
end
