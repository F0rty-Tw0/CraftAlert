local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- "LF Fiery, have mats": the one word "fiery" is the enchant Fiery Weapon (user ruling 2026-12-28, an
-- exception to the second word of 2026-10-20), and every other fiery thing keeps its outcome (FieryName).
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR
local FIERY = "item:enchant weapon - fiery weapon"

-- withFiery: somebody knows the enchant. The tailor's Fiery Cord and Fiery Slippers leave "fiery" to no
-- recipe as a short name.
local function openIndex(withFiery)
  local ns = Fixture.load("forever")
  Fixture.items[6201], Fixture.items[6202] = { "INVTYPE_BAG", 1, 0 }, { "INVTYPE_BAG", 1, 0 }
  Fixture.itemIndex(ns, function(db)
    db.characters = {
      ["Tai-Realm"] = Fixture.character({ TAILOR }, {
        [1] = { item = 601, name = "Fiery Cord", prof = TAILOR },
        [2] = { item = 602, name = "Silk Sash", prof = TAILOR },
        [3] = { item = 603, name = "Silk Hood", prof = TAILOR },
        [4] = { item = 6201, name = "Silk Sack", prof = TAILOR },
        [5] = { item = 6202, name = "Wool Sack", prof = TAILOR },
        [6] = { item = 606, name = "Fiery Drape", prof = TAILOR },
      }),
      ["Ench-Realm"] = Fixture.character({ ENCH }, {
        [11] = withFiery and { name = "Enchant Weapon - Fiery Weapon", prof = ENCH } or nil,
        [12] = { name = "Enchant Boots - Minor Speed", prof = ENCH },
      }),
    }
  end)
  return ns
end

local function expectAll(ns, outcome, lines)
  for _, line in ipairs(lines) do
    Fixture.expect(ns, line, outcome)
  end
end

local BARE = {
  "LF Fiery, have mats 75s tip",
  "lf fiery",
  "LF FIERY!",
  "WTB fiery pls",
  "LF fiery 4g",
  "anyone have fiery?",
  "LF someone with fiery",
  "LF fiery, back in 5",
  "LF fiery back in 5",
  "LF crusader/fiery",
  "LF crusader and fiery",
}

local function testBareWord()
  local ns = openIndex(true)
  expectAll(ns, FIERY, BARE)
  expectAll(ns, FIERY, {
    "WTB fiery enchant",
    "LF enchanter fiery",
    "LF fiery on my sword",
    "LF fiery axe",
    "LF 1h fiery",
    "LF fiery on main hand",
    "LF fiery main-hand",
    "LF fiery for offhand",
    "LF fiery off hand",
    "can someone do fiery",
  })
  local result = Fixture.expect(ns, "LF Fiery, have mats 75s tip", FIERY)
  Assert.equal(Fixture.why(result), "lf+fiery")
end

local function testOtherFieryThings()
  local ns = openIndex(true)
  local other = {
    "LF fiery core",
    "LF fiery plate gauntlets",
    "LF fiery war axe",
    "LF fiery bracers",
    "LF fiery on gloves",
    "LF fiery boots",
    "LF fiery robe",
    "LF blazing fiery",
    "LF fiery back", -- a cloak
    "LF fiery hand",
    "LF fiery hood",
    "LF fiery ring",
    "anyone seen fiery, back in 2h",
    "anyone know where fiery drops",
    "need heals, i have fiery",
  }
  for _, line in ipairs(other) do
    local got = Fixture.outcome(ns, line)
    Assert.truthy(got ~= FIERY, line .. ": " .. got)
  end
  expectAll(
    ns,
    "stop:nomatch",
    { "LF fiery core", "LF fiery war axe", "anyone seen fiery, back in 2h", "anyone know where fiery drops", "LF fire weapon" }
  )
  expectAll(ns, "stop:intent", { "enchanter, fiery, somebody told me" })
  expectAll(ns, "profession:" .. TAILOR, { "LF fiery bag", "LF fiery bags", "LF tailor fiery" })
  expectAll(ns, "item:601", { "LF fiery cord" })
end

-- Nobody knows it: never another recipe.
local function testUnknown()
  local ns = openIndex(false)
  expectAll(ns, "stop:nomatch", BARE)
  ns = Book.open(function(crafter)
    crafter.recipes[13898] = nil
  end)
  for _, line in ipairs({ "LF fiery", "LF fiery, have mats", "LF enchanter fiery", "WTB fiery enchant" }) do
    Assert.truthy(Book.answer(ns, line) ~= "A", line)
  end
end

return function()
  testBareWord()
  testOtherFieryThings()
  testUnknown()
  Fixture.items[6201], Fixture.items[6202] = nil, nil
  Wow.reset()
end
