local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- User complaint 2026-12-27 ("LF striking +9"): on Forever an enchant's own word is often everyday
-- chat (Constants.everydayEnchants). Such a word counts only beside a second one, as kind c does.
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR
local character, expect = Fixture.character, Fixture.expect

local function everydayIndex(ns)
  local db = ns.Defaults.Db()
  db.characters["Ench-Realm"] = character({ ENCH }, {
    [1] = { name = "Enchant Gloves - Fishing", prof = ENCH },
    [2] = { name = "Enchant Gloves - Skinning", prof = ENCH },
    [3] = { name = "Enchant Boots - Speed", prof = ENCH },
    [4] = { name = "Enchant Weapon - Striking", prof = ENCH },
    [5] = { name = "Enchant Weapon - Lesser Striking", prof = ENCH },
    [6] = { name = "Enchant Weapon - Mongoose", prof = ENCH },
    [7] = { name = "Enchant Cloak - Stealth", prof = ENCH },
    [8] = { name = "Enchant Boots - Fortitude", prof = ENCH },
  })
  db.characters["Tai-Realm"] = character({ TAILOR }, {})
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
end

-- Everyday words one letter away from a recipe's word are no typos of it.
local function testEverydayNeighbours()
  local ns = Fixture.load()
  local db = ns.Defaults.Db()
  db.characters["Ench-Realm"] = character({ ENCH }, {
    [1] = { name = "Enchant Boots - Speed", prof = ENCH },
    [2] = { name = "Enchant Chest - Stats", prof = ENCH },
    [3] = { name = "Enchant Gloves - Skinning", prof = ENCH },
  })
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  for _, line in ipairs({
    "LF enchanter, will spend 5g",
    "LF enchanter for my steed",
    "LF enchanter, state your price",
    "LF ench, status?",
    "LF enchanter, starts now",
    "LF enchanter who stays, back in 5",
    "LF enchanter who stays back",
    "LF enchanter for spinning",
  }) do
    expect(ns, line, "profession:" .. ENCH)
  end
  expect(ns, "LF enchanter speeed", "item:enchant boots - speed")
  expect(ns, "LF ench chest 4 states", "item:enchant chest - stats", "a likely typo of stats")
  expect(ns, "LF enchanter skining", "item:enchant gloves - skinning")
  -- Beside "chest" three of them are "stats" after all.
  for _, line in ipairs({
    "LF +4 starts on chest",
    "LF all state to chest",
    "LF chest starts",
    "LF chest starts, back in 5",
    "LF +4 stays to my chest",
    "LF enchanter +4 starts to chest",
    "LF +4 starts chest enchant",
    "LF chest starts enchant",
    "LF chest all starts",
    "LF chest starts pls",
    "LF chest starts plz",
    "LF chest all state please",
    "LF chest starts pst",
    "LF chest starts have mats",
    "LF chest starts i have mats",
    "LF chest starts mats ready",
    "LF chest starts 5g",
    "LF chest starts pls, back in 5",
    "LF chest starts tip 5g",
    "LF chest starts tipping 5g",
    "LF chest starts got mats",
    "LF chest starts with my mats",
    "LF chest starts my mats",
    "LF chest starts 50s",
    "LF chest starts for my warrior",
    "LF chest starts asap",
    "LF chest starts ty",
    "LF chest starts thx, back in 5",
    "LF chest stays thx back in 5",
    "LF chest state i have mats",
    "LF chest state have mats",
    "LF chest all state mats",
    "LF chest all state my mats",
    "LF chest all state mats, back in 5",
    "LF chest all state mats back in 5",
    "LF chest all state price",
    "LF chest all state your mats",
    "LF chest all state offering 5g",
    "LF chest - all state",
    "LF chest all starts price",
    "LF chest all starts your price?",
  }) do
    expect(ns, line, "item:enchant chest - stats")
  end
  for _, line in ipairs({
    "LF enchanter for chest state your price",
    "LF enchanter chest starts now",
    "LF enchanter for chest, state your price",
    "LF enchanter, state your price, chest",
    "LF enchanter chest, starts",
    "LF enchanter chest starts back in 5",
    "LF enchanter chest starts at 5g",
    "LF enchanter chest, all starts pls",
    "LF enchanter chest all, starts pls",
    "LF enchanter, starts on, chest",
    "LF enchanter status on chest",
    "LF enchanter will spend 5g on boots", -- not a typo of "speed" there
    "LF enchanter chest state mats",
    "LF enchanter chest - state your price",
    "LF enchanter chest, all state your price",
  }) do
    expect(ns, line, "profession:" .. ENCH)
  end
  -- "State mats" asks which mats are needed.
  for _, line in ipairs({
    "LF plate chest state mats and price",
    "LF someone to make mail chest state mats please",
    "LF someone to craft chest state my mats",
    "LF plate chest state will pay",
    "LF chest state for tailor",
    "LF chest state mats",
    "LF chest, all state mats",
    "LF chest all, state mats",
    "LF chest starts now",
    "LF chest starts in 5",
    "LF chest starts back in 5",
  }) do
    expect(ns, line, "stop:nomatch")
  end
end

return function()
  testEverydayNeighbours()
  local ns = Fixture.load()
  everydayIndex(ns)
  for _, line in ipairs({
    "LF fishing",
    "LF striking +9",
    "anyone fishing in STV?",
    "LF skinning knife",
    "anyone know the speed of this boat",
    "need stealth for this run",
    "need fortitude pls",
    "LF fishing for my tailor", -- the customer's own character is no profession asked for
    "need stealth for my new tailor alt",
    "LF tank striking in 2h", -- a time
    "LF fishing dagger", -- a weapon is no second word for a glove enchant
    "need fihsing trainer", -- by typo
    "LF fishing buddy, back in 5", -- "back" is no second word (Slang.wordGroupsOnly)
  }) do
    expect(ns, line, "stop:nomatch")
  end
  expect(ns, "LF gloves fishing", "item:enchant gloves - fishing")
  expect(ns, "LF fishing, gloves", "item:enchant gloves - fishing", "the second word may stand anywhere")
  expect(ns, "LF gloves fihsing", "item:enchant gloves - fishing", "by typo")
  expect(ns, "LF striking on my weapon", "item:enchant weapon - striking")
  -- The recipe's own profession is a second word too, and so is a weapon for a weapon enchant.
  expect(ns, "LF enchanter fishing", "item:enchant gloves - fishing")
  expect(ns, "LF fishing enchant", "item:enchant gloves - fishing")
  expect(ns, "need someone to do my enchant, fishing", "item:enchant gloves - fishing", "a job, no character")
  expect(ns, "LF ench: skinning", "item:enchant gloves - skinning")
  expect(ns, "LF striking on dagger", "item:enchant weapon - striking")
  expect(ns, "WTB striking on 1h", "item:enchant weapon - striking")
  expect(ns, "LF enchanter fihsing", "item:enchant gloves - fishing", "by typo")
  expect(ns, "LF strikng dagger", "item:enchant weapon - striking", "by typo")
  expect(ns, "Any tailor around can drop a spinning wheel?", "profession:" .. TAILOR)
  expect(ns, "need someone to do my enchants, fishing", "item:enchant gloves - fishing", "a job, no character")
  expect(ns, "LF someone, mats are my, enchanter fishing", "item:enchant gloves - fishing", "a comma ends my")
  expect(ns, "LF fishing for my level 60 enchanter", "stop:nomatch")
  for _, word in ipairs({ "2h", "mh", "mainhand" }) do
    expect(ns, "LF striking " .. word, "item:enchant weapon - striking")
  end
  for _, line in ipairs({ "on my wep", "on wpn", "on weps", "offhand", "on main hand", "on my main-hand", "on my off hand" }) do
    expect(ns, "LF striking " .. line, "item:enchant weapon - striking")
  end
  expect(ns, "LF striking, hand over 5g", "stop:nomatch", "hand alone is everyday chat")
  expect(ns, "LF striking on main, hand over 5g", "stop:nomatch", "a comma parts main and hand")
  expect(ns, "LF fishing main hand", "stop:nomatch", "no weapon enchant")
  expect(ns, "LF someone for my enchanting order: speed", "item:enchant boots - speed", "an order, no character")
  expect(ns, "need someone to do my enchanting, fishing", "item:enchant gloves - fishing", "a job, no character")
  expect(ns, "LF fishing for my enchanting alt", "stop:nomatch")
  -- A distinctive name needs no second word.
  expect(ns, "lf mongoose", "item:enchant weapon - mongoose")
  expect(ns, "lf mongose", "item:enchant weapon - mongoose")
  local everyday = "fishing herbalism skinning mining speed stats resistance recovery absorption deflection stealth subtlety fortitude"
  local weapon = "insight impact striking revelation"
  for word in string.gmatch(everyday .. " " .. weapon, "%a+") do
    local kind = string.find(weapon, word, 1, true) and "weapon" or nil
    local db = ns.Defaults.Db()
    local slot = kind == "weapon" and "Weapon" or "Gloves"
    db.characters["Ench-Realm"] = character({ ENCH }, { [1] = { name = "Enchant " .. slot .. " - " .. word, prof = ENCH } })
    ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
    expect(ns, "LF " .. word, "stop:nomatch", word)
    expect(ns, "LF " .. word .. " dagger", kind == "weapon" and "item:enchant weapon - " .. word or "stop:nomatch", word)
  end
  Wow.reset()
end
