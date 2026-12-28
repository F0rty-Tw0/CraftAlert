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
  [23] = { "INVTYPE_ROBE", 4, 1 },
  [31] = { "INVTYPE_WEAPON", 2, 7 },
  [32] = { "INVTYPE_WEAPON", 2, 7 },
}

local function stubItems()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = ITEMS[itemID]
      if item then
        return itemID, "type", "subtype", item[1], 0, item[2], item[3]
      end
    end,
  })
end

local function load()
  local ns = Fixture.load()
  stubItems()
  local db = ns.Defaults.Db()
  db.characters["Ench-Realm"] = character({ ENCH }, {
    [101] = { item = 1, name = "Runed Arcanite Rod", prof = ENCH },
    [102] = { item = 2, name = "Brilliant Wizard Oil", prof = ENCH },
    [103] = { name = "Enchant Boots - Speed", prof = ENCH },
    [104] = { name = "Enchant Gloves - Minor Haste", prof = ENCH },
    [106] = { name = "Enchant Shield - Stamina", prof = ENCH },
    [105] = { name = "Enchant Cloak - Resistance", prof = ENCH },
    [107] = { name = "Enchant Weapon - Lifestealing", prof = ENCH },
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

-- Every word for a slot that a known enchant goes on fits it, also those Words.slotClass leaves out, on every
-- flavor; so does every weapon word. The tailor's robes and the smith's swords do not get such a line.
local function testSlotSynonyms()
  local STATS, STEPS, DEFLECT, SKIN = "chest - stats", "boots - speed", "bracer - deflection", "gloves - skinning"
  local rows = {
    { "LF stats tunic", STATS },
    { "LF stats breastplate", STATS },
    { "need stats robes", STATS },
    { "LF stats chestguard, back in 5", STATS },
    { "LF stats chestguard back in 5", STATS },
    { "LF speed treads", STEPS },
    { "LF speed sabatons", STEPS },
    { "LF deflection cuffs", DEFLECT },
    { "LF deflection bindings", DEFLECT },
    { "LF skinning grips", SKIN },
    { "LF skinning handguards", SKIN },
    { "LF chill swords", "weapon - icy chill" },
    { "LF leeching helm", "helm - hex of leeching" },
    { "LF leeching helmet", "helm - hex of leeching" },
    { "LF scavenger shoulder", "shoulder - boon of the scavenger" },
    { "LF scavenger shoulders", "shoulder - boon of the scavenger" },
  }
  for _, flavor in ipairs({ "retail", "forever", "era" }) do
    local ns = Fixture.load(flavor ~= "retail" and flavor or nil)
    local isEra = flavor == "era" -- Classic keys a profession by its name
    local ench, smith, tailor = isEra and "enchanting" or ENCH, isEra and "blacksmithing" or BS, isEra and "tailoring" or TAILOR
    stubItems()
    local db = ns.Defaults.Db()
    local recipes = {}
    for id, name in ipairs({
      "Chest - Stats",
      "Boots - Speed",
      "Bracer - Deflection",
      "Gloves - Skinning",
      "Weapon - Icy Chill",
      "Helm - Hex of Leeching",
      "Shoulder - Boon of the Scavenger",
    }) do
      recipes[id] = { name = "Enchant " .. name, prof = ench }
    end
    db.characters["Ench-Realm"] = character({ ench }, recipes)
    db.characters["Smith-Realm"] = character({ smith }, {
      [111] = { item = 11, name = "Old Steel Dome", prof = smith },
      [112] = { item = 12, name = "New Steel Dome", prof = smith },
      [131] = { item = 31, name = "Old Steel Edge", prof = smith },
      [132] = { item = 32, name = "New Steel Edge", prof = smith },
    })
    db.characters["Tailor-Realm"] = character({ tailor }, {
      [122] = { item = 22, name = "Woven Gown", prof = tailor },
      [123] = { item = 23, name = "Woven Dress", prof = tailor },
    })
    ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
    for _, row in ipairs(rows) do
      expect(ns, row[1], "item:enchant " .. row[2], flavor .. ": " .. row[1])
    end
    expect(ns, "LF leeching belt", "stop:nomatch", flavor) -- no known enchant goes on it
    expect(ns, "LF stats helm", "item:enchant chest - stats", flavor) -- a helm takes enchants here
  end
end

return function()
  testSlotSynonyms()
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
    { "LF brilliant weapon", OIL },
    { "LF brilliant weapon oil", OIL },
    { "LF arcanite rod", ROD },
    { "LF speed head", SPEED }, -- an everyday word, which fits every hit
    -- A rod goes on no weapon.
    { "LF arcanite weapon", "stop:nomatch" },
    { "WTB arcanite weapons, back in 5", "stop:nomatch" },
    { "WTB arcanite weapons back in 5", "stop:nomatch" },
    { "LF arcanite rod weapon", ROD },
    { "LF arcanite, weapon", ROD },
    { "LF enchanter arcanite weapon", ROD },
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
