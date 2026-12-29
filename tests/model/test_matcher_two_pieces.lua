local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- User ruling 2026-12-27: two armor pieces and one armor type, typed or the sender's class's, are a
-- profession lead when at least one of the pieces can be crafted in that type.
local BS, LW, TAILOR, ENCH = Fixture.BS, Fixture.LW, Fixture.TAILOR, Fixture.ENCH
local character, expect, why = Fixture.character, Fixture.expect, Fixture.why
local WARRIOR, MAGE = "Player-1-W", "Player-1-M"

-- plate: belt, legs, boots, helm. leather: belt, helm. cloth: belt, cloak. No plate gloves.
local function pieces(ns)
  Fixture.itemIndex(ns, function(db)
    local smith = db.characters["Smith-Realm"].recipes
    smith[3] = { item = 503, name = "Radiant Stompers", prof = BS }
    smith[4] = { item = 504, name = "Radiant Crown", prof = BS }
    db.characters["Lw-Realm"] = character({ LW }, {
      [5] = { item = 701, name = "Hidemaw Strap", prof = LW },
      [6] = { item = 702, name = "Hidemaw Cowl", prof = LW },
    })
    db.characters["Tai-Realm"] = character({ TAILOR }, {
      [7] = { item = 601, name = "Silk Sash", prof = TAILOR },
      [8] = { item = 606, name = "Silk Drape", prof = TAILOR },
    })
  end)
  Fixture.stubClasses({ [WARRIOR] = "WARRIOR", [MAGE] = "MAGE" })
end

local function testTyped()
  local ns = Fixture.load()
  pieces(ns)
  local result = assert(expect(ns, "lfc plate boots helm", "profession:" .. BS))
  Assert.equal(why(result), "lfc+plate+boots+helm")
  Assert.equal(result.entryCount, 2, "the boots and the helm")
  expect(ns, "LF crafter plate boots and helm", "profession:" .. BS)
  expect(ns, "LF plate chest and legs", "profession:" .. BS, "legs alone, a word of its own beside plate")
  -- One piece can be crafted: the lead names the profession, since the customer wants both.
  result = assert(expect(ns, "lfc plate boots gloves", "profession:" .. BS, "no plate gloves"))
  Assert.equal(why(result), "lfc+plate+boots", "a piece nobody crafts is no reason")
  expect(ns, "lfc leather boots helm", "profession:" .. LW, "leather boots: none")
  expect(ns, "lfc plate boots helm and cloak", "profession:" .. BS, "a slot without an armor type hides nothing")
  expect(ns, "lfc leather boots gloves", "stop:nomatch", "neither piece")
  expect(ns, "lfc mail boots helm", "stop:nomatch", "nobody crafts mail")
  expect(ns, "lfc plate boots mail helm", "stop:nomatch", "two armor types")
  expect(ns, "lfc plate boots shoes", "item:503", "one slot")
  expect(ns, "LF tailor plate boots helm", "profession:" .. TAILOR, "the named profession")
  expect(ns, "LF blacksmith plate boots helm", "profession:" .. BS)
  expect(ns, "LF enchanter plate boots helm", "stop:nomatch", "no enchanter")
end

-- Everyday words (Slang.everydaySlot) name no piece unless a cue word is next to them, with or without punctuation.
-- User ruling 2026-12-28 ("LF robe, back in 5" shall alert): beside one piece they are left out, so the line asks
-- for that piece. Until then these lines were silent.
local function testEverydayWords()
  local ns = Fixture.load()
  pieces(ns)
  for _, line in ipairs({
    "LF plate boots, back in 5",
    "LF plate boots back in 5",
    "LF plate boots, head to org",
    "LF plate boots head to org",
    "LF plate boots, ring me",
    "LF plate boots, need a hand",
  }) do
    local result = assert(expect(ns, line, "item:503"))
    Assert.equal(why(result), "lf+plate+boots", line)
  end
  expect(ns, "LF plate boots helm, back in 5", "profession:" .. BS, "two pieces beside it")
  expect(ns, "LF plate boots, head crafter", "profession:" .. BS, "a cue word next to head")
  -- No armor word and no cue word: "legs" asks for nothing, with "head" beside it or left out.
  expect(ns, "need someone with legs, head to org", "stop:nomatch")
  expect(ns, "need someone with legs head to org", "stop:nomatch")
end

local function testInferred()
  local ns = Fixture.load()
  pieces(ns)
  local result = assert(expect(ns, "LF belt and boots", "profession:" .. BS, nil, WARRIOR))
  Assert.equal(why(result), "lf+belt+boots+plate (warrior)")
  expect(ns, "LF belt and boots", "profession:" .. TAILOR, "cloth: the belt alone", MAGE)
  expect(ns, "LF boots and gloves", "stop:nomatch", "no cloth boots or gloves", MAGE)
end

-- Several recipes hit by name (step 4.2) keep the ones that are a named piece.
local function testNamedSet()
  local ns = Fixture.load()
  Fixture.itemIndex(ns, function(db)
    local smith = db.characters["Smith-Realm"].recipes
    smith[3] = { item = 503, name = "Radiant Plate Boots", prof = BS }
    smith[4] = { item = 504, name = "Radiant Plate Helm", prof = BS }
    smith[5] = { item = 507, name = "Radiant Plate Gloves", prof = BS }
    db.characters["Ench-Realm"] = character({ ENCH }, { [9] = { item = 510, name = "Plate Sigil", prof = ENCH } })
  end)
  local result = assert(expect(ns, "LF radiant plate for boots and helm", "profession:" .. BS))
  Assert.equal(result.entryCount, 2, "not the gloves")
end

local function expectAll(ns, lines, want, guids)
  for _, line in ipairs(lines) do
    for _, guid in ipairs(guids) do
      expect(ns, line, want, line .. " (" .. guid .. ")", guid)
    end
  end
end

-- cloth: robe, gloves, cloak, and a bag. plate: belt, legs, gloves. An enchanter with cloaks and gloves.
-- dropped: the recipe left out.
local function clothes(ns, dropped)
  Fixture.items[611], Fixture.items[612] = { "INVTYPE_ROBE", 4, 1 }, { "INVTYPE_HAND", 4, 1 }
  Fixture.items[613] = { "INVTYPE_BAG", 1, 0 }
  Fixture.itemIndex(ns, function(db)
    db.characters["Smith-Realm"].recipes[3] = { item = 507, name = "Radiant Fists", prof = BS }
    local tailor = {
      [5] = { item = 611, name = "Silk Gown", prof = TAILOR },
      [6] = { item = 612, name = "Silk Mitts", prof = TAILOR },
      [7] = { item = 606, name = "Silk Drape", prof = TAILOR },
      [8] = { item = 613, name = "Silk Pack", prof = TAILOR },
    }
    tailor[dropped or 0] = nil
    db.characters["Tai-Realm"] = character({ TAILOR }, tailor)
    db.characters["Ench-Realm"] = character({ ENCH }, {
      [31] = { name = "Enchant Cloak - Lesser Agility", prof = ENCH },
      [32] = { name = "Enchant Gloves - Greater Strength", prof = ENCH },
    })
  end)
  Fixture.stubClasses({ [WARRIOR] = "WARRIOR", [MAGE] = "MAGE" })
end

local UNKNOWN = "Player-1-U"
local EVERYONE = { UNKNOWN, MAGE, WARRIOR }

-- User ruling 2026-12-28: a bag or a cloak has no armor type, so beside one piece the sender's class says nothing
-- and a typed armor word is about the piece alone.
local function testBesideBagOrCloak()
  local ns = Fixture.load()
  clothes(ns)
  expectAll(ns, {
    "LF bags and robe",
    "LF robe, bag",
    "LF cloak and gloves",
    "LF gloves and cloak crafted",
    "LF robe and cloak",
    "can you please craft robe and bag",
    "LF robe and cloak, back in 5",
    "LF robe and cloak back in 5",
    "LF cloth gloves and cloak",
    "LF cloth gloves, cape",
    "LF cloth gloves and cloak, back in 5",
    "LF cloth gloves and cloak back in 5",
    "LF cloth robe, bags and cloak",
    "LF tailor for robe and cloak",
    "LF enchanter or tailor for robe and cloak",
  }, "profession:" .. TAILOR, EVERYONE)
  Assert.equal(why(assert(expect(ns, "LF bags and robe", "profession:" .. TAILOR, nil, MAGE))), "lf+bags+robe")
  local result = assert(expect(ns, "LF leather gloves and cloak", "profession:" .. TAILOR))
  Assert.equal(result.entryCount, 1, "the cloak, no cloth gloves")
  Assert.equal(why(result), "lf+leather+gloves+cloak")
end

-- Nobody makes the cloak: the piece still counts.
local function testBesideUnknownCloak()
  local ns = Fixture.load()
  clothes(ns, 7)
  expectAll(ns, { "LF robe and cloak" }, "item:611", { MAGE })
  expectAll(ns, { "LF cloth robe and cloak" }, "profession:" .. TAILOR, EVERYONE)
  expectAll(ns, { "LF plate gloves and cloak" }, "profession:" .. BS, EVERYONE)
end

local function testBesideKeepsOutcome()
  local ns = Fixture.load()
  clothes(ns)
  expectAll(ns, { "LF robe", "LF robe, back in 5", "LF robe back in 5", "LF robe, ring me" }, "stop:nomatch", { WARRIOR })
  expectAll(ns, { "LF bag" }, "item:613", EVERYONE)
  expectAll(ns, { "LF enchant cloak and gloves", "LF enchanter for gloves and cloak" }, "profession:" .. ENCH, EVERYONE)
  expectAll(ns, { "LF BS for belt and cloak" }, "item:501", EVERYONE)
  expectAll(ns, { "LF BS for plate belt and cloak" }, "profession:" .. BS, EVERYONE)
  expectAll(ns, { "LF robe, cloak and sword", "LF cloth robe, cloak and sword" }, "stop:nomatch", EVERYONE)
  expectAll(ns, { "LF cloth shield", "LF leather cloak" }, "stop:nomatch", EVERYONE)
  expectAll(ns, { "LF cloth back", "LF cloth cloak" }, "item:606", EVERYONE)
end

-- "My gloves and cloak enchanted": the customer has the pieces and wants an enchanter, whatever their class.
local function testEnchantedPieces()
  local ns = Fixture.load()
  clothes(ns)
  expectAll(ns, {
    "need my gloves and cloak enchanted",
    "need my gloves and cloak enchanted, back in 5",
    "need my gloves and cloak enchanted back in 5",
    "need robe and bag enchanted",
    "need robe and bags enchanted, will head to you",
    "need robe and bags enchanted will head to you",
    "LF someone to get my robe and cloak enchanted, have mats",
    "need gloves and cloak to be enchanted",
    "need my cloak enchanted",
    "need my robe enchanted pls",
    "LF enchantr for gloves and cloak",
    "LF encahnter for robe and cloak, ring me",
  }, "profession:" .. ENCH, EVERYONE)
  -- "Enchanted" starts an item's name, or belongs to another thought.
  expectAll(ns, {
    "LF cloak, enchanted runecloth bag",
    "LF cloak and enchanted runecloth bag",
    "LF cloak enchanted runecloth bag",
    "LF robe and enchanted mageweave bag",
    "LF tailor for robe and cloak enchanted",
  }, "profession:" .. TAILOR, EVERYONE)
  expectAll(ns, { "LF cloth cloak, enchanted to meet you", "LF cloth cloak, back in 5, enchanted" }, "item:606", EVERYONE)
  -- The customer would also take an enchanted one.
  expectAll(ns, {
    "LF cloth cloak enchanted is fine too",
    "LF cloth cloak enchanted is ok",
    "LF cloth cloak enchanted or not",
    "LF cloth cloak enchanted or not, back in 5",
    "LF cloth cloak enchanted fine too",
    "LF cloth cloak enchanted is also ok",
    "LF cloth cloak enchanted is great",
    "LF cloth cloak enchanted or plain",
  }, "item:606", EVERYONE)
  expectAll(ns, {
    "need cloak enchanted, is fine if i wait",
    "need cloak enchanted is anyone on",
    -- The piece is the customer's own.
    "need my cloak enchanted is ok price 5g",
    "need my cloak enchanted or not gonna raid",
  }, "profession:" .. ENCH, EVERYONE)
end

-- "back", "head", "hand" and "ring" beside one piece, from a class that takes an armor word.
local function testEverydayWordsInferred()
  local ns = Fixture.load()
  clothes(ns)
  for _, line in ipairs({
    "LF robe, back in 5",
    "LF robe back in 5",
    "LF robe, i can head to you",
    "LF robe i can head to you",
    "LF robe, will hand over mats",
    "LF robe will hand over mats",
    "LF robe, mats on hand",
    "LF robe, ring me",
    "LF robe ring me",
  }) do
    local result = assert(expect(ns, line, "item:611", line, MAGE))
    Assert.equal(why(result), "lf+robe+cloth (mage)", line)
  end
  expectAll(ns, { "LF cloth robe, back in 5", "LF cloth robe back in 5", "LF cloth robe, ring me" }, "item:611", EVERYONE)
  expectAll(ns, { "LF belt, back in 5", "LF belt back in 5" }, "item:501", { UNKNOWN, WARRIOR })
  expectAll(ns, { "LF plate legs", "LF plate legs, back in 5" }, "item:502", EVERYONE)
end

return function()
  testTyped()
  testEverydayWords()
  testInferred()
  testNamedSet()
  testBesideBagOrCloak()
  testBesideUnknownCloak()
  testBesideKeepsOutcome()
  testEnchantedPieces()
  testEverydayWordsInferred()
  Wow.reset()
end
