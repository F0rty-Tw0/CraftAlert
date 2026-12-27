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

-- Everyday words (Slang.everydaySlot) name no piece unless a cue word is next to them, with or
-- without punctuation: the outcome before the ruling stays.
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
    expect(ns, line, "stop:nomatch")
  end
  expect(ns, "LF plate boots helm, back in 5", "profession:" .. BS, "two pieces beside it")
  expect(ns, "LF plate boots, head crafter", "profession:" .. BS, "a cue word next to head")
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

return function()
  testTyped()
  testEverydayWords()
  testInferred()
  testNamedSet()
  Wow.reset()
end
