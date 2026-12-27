local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- §6.4: the plural of a slot, weapon or container word is the same word to a buyer ("LF bags"),
-- so it reads exactly as its singular in every step: 4.2 (slot filter, companion word), 4.3
-- (enchant slot) and 4.4.
local BS, TAILOR, LW, ENCH = Fixture.BS, Fixture.TAILOR, Fixture.LW, Fixture.ENCH
local JC = 755

local ITEMS = {
  [2001] = { "INVTYPE_BAG", 1, 0 },
  [2002] = { "INVTYPE_CLOAK", 4, 1 },
  [2003] = { "INVTYPE_ROBE", 4, 1 },
  [2004] = { "INVTYPE_WRIST", 4, 1 },
  [2005] = { "INVTYPE_WRIST", 4, 4 },
  [2006] = { "INVTYPE_WAIST", 4, 4 },
  [2007] = { "INVTYPE_HEAD", 4, 4 },
  [2008] = { "INVTYPE_SHIELD", 4, 6 },
  [2009] = { "INVTYPE_FINGER", 4, 0 },
  [2010] = { "INVTYPE_NECK", 4, 0 },
  [2011] = { "INVTYPE_WEAPON", 2, 0 }, -- axe
  [2012] = { "INVTYPE_WEAPON", 2, 4 }, -- mace
  [2013] = { "INVTYPE_WEAPON", 2, 7 }, -- sword
  [2014] = { "INVTYPE_2HWEAPON", 2, 10 }, -- staff
  [2015] = { "INVTYPE_WEAPON", 2, 15 }, -- dagger
  [2016] = { "INVTYPE_RANGEDRIGHT", 2, 19 }, -- wand
  [2017] = { "INVTYPE_RANGED", 2, 2 }, -- bow
  [2018] = { "INVTYPE_RANGEDRIGHT", 2, 3 }, -- gun
  [2019] = { "INVTYPE_RANGEDRIGHT", 2, 18 }, -- crossbow
  [2020] = { "INVTYPE_2HWEAPON", 2, 6 }, -- polearm
}

local PLURALS = {
  bag = "bags",
  cloak = "cloaks",
  cape = "capes",
  robe = "robes",
  wrist = "wrists",
  belt = "belts",
  helm = "helms",
  helmet = "helmets",
  shield = "shields",
  ring = "rings",
  necklace = "necklaces",
  amulet = "amulets",
  axe = "axes",
  mace = "maces",
  sword = "swords",
  staff = "staves",
  dagger = "daggers",
  wand = "wands",
  bow = "bows",
  gun = "guns",
  crossbow = "crossbows",
  polearm = "polearms",
}

local function pluralIndex(ns)
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = ITEMS[itemID]
      if item then
        return itemID, "type", "subtype", item[1], 0, item[2], item[3]
      end
    end,
  })
  local db = ns.Defaults.Db()
  local recipes = {
    [TAILOR] = { [2001] = "Netherwoven Pack", [2002] = "Silk Drapery", [2003] = "Silk Gown", [2004] = "Courtly Wrists" },
    [BS] = { [2005] = "Iron Vambrace", [2006] = "Thick Plate Belt", [2007] = "Iron Cap", [2008] = "Iron Wall" },
    [JC] = { [2009] = "Gem Loop", [2010] = "Gem Torc" },
    [LW] = {},
  }
  for id = 2011, 2020 do
    recipes[LW][id] = "Oddment" .. id
  end
  for prof, names in pairs(recipes) do
    local stored = {}
    for id, name in pairs(names) do
      stored[id] = { item = id, name = name, prof = prof }
    end
    db.characters["C" .. prof .. "-Realm"] = Fixture.character({ prof }, stored)
  end
  db.characters["Ench-Realm"] = Fixture.character({ ENCH }, {
    [31] = { name = "Enchant Cloak - Agility", prof = ENCH },
    [32] = { name = "Enchant Weapon - Mongoose", prof = ENCH },
  })
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
end

return function()
  local ns = Fixture.load()
  pluralIndex(ns)
  local expect = Fixture.expect
  local warrior = "Player-1-W"
  Fixture.stubClasses({ [warrior] = "WARRIOR" })
  for singular, plural in pairs(PLURALS) do
    for _, line in ipairs({
      "LF %s",
      "LF %s crafter",
      "WTB 2 %s pls",
      "need help, my %s are full",
      "LF thick plate %s", -- step 4.2: a slot word after an alias
      "LF thick plate, %s in 5",
      "LF netherwoven %s", -- a lone one-word alias needs a companion word
      "LF 20 agility %s", -- step 4.3
      "LF crafter, %s me", -- step 4.7: a named want or everyday chat
      "LF belt %s",
      "LF jc %s",
    }) do
      for _, guid in ipairs({ false, warrior }) do
        local one = Fixture.outcome(ns, string.format(line, singular), guid or nil)
        local many = Fixture.outcome(ns, string.format(line, plural), guid or nil)
        Assert.equal(many, one, string.format(line, plural))
      end
    end
  end
  expect(ns, "LF bags", "item:2001")
  expect(ns, "LF 16 slot bags", "item:2001")
  expect(ns, "LF cloaks", "item:2002")
  expect(ns, "LF swords crafter", "item:2013")
  expect(ns, "LF agility on cloaks", "item:enchant cloak - agility")
  -- The recipe's own last word is a slot word, not a nickname of the cloth item.
  expect(ns, "LFC plate wrists", "item:2005")
  expect(ns, "LFC leather wrists", "stop:nomatch", "nobody makes leather bracers")
  expect(ns, "LF courtly wrists", "item:2004", "the full name still matches")
  -- "rings" needs a partner or a cue, as "ring" does (§6.4), and never filters an alias.
  expect(ns, "LF rings", "stop:nomatch")
  expect(ns, "LF rings crafter", "item:2009")
  expect(ns, "LF guild for rings, back in 5", "stop:nomatch")
  expect(ns, "LF thick plate rings", "item:2006")
  expect(ns, "LF thick plate, rings a bell", "item:2006")
  Wow.reset()
end
