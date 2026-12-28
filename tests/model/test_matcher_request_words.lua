local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- Requests without a word of the settings list (user ruling 2026-12-28): someone, "how much", "price?",
-- "buying" and "LFG enchanter", each only in its place in the line (RequestWords).
local BS, ENCH, TAILOR = Fixture.BS, Fixture.ENCH, Fixture.TAILOR
local FIERY = "item:enchant weapon - fiery weapon"

local function openIndex(ns)
  Fixture.itemIndex(ns, function(db)
    db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, {
      [1] = { item = 603, name = "Silk Hood", prof = TAILOR },
      [2] = { item = 604, name = "Silk Pants", prof = TAILOR },
    })
    db.characters["Ench-Realm"] = Fixture.character({ ENCH }, { [11] = { name = "Enchant Weapon - Fiery Weapon", prof = ENCH } })
  end)
end

local function expectAll(ns, outcome, lines)
  for _, line in ipairs(lines) do
    Fixture.expect(ns, line, outcome)
  end
end

local function testRequests()
  local ns = Fixture.load()
  openIndex(ns)
  expectAll(ns, FIERY, {
    "someone do fiery weapon pls",
    "Somebody with fiery weapon?",
    "anybody with fiery weapon?",
    "can someone do fiery weapon",
    "hi, can somebody do fiery weapon?",
    "could anybody do fiery weapon",
    "would someone do fiery weapon",
    "will somebody do fiery weapon",
    "is there someone with fiery weapon",
    "hey is there anybody with fiery weapon",
    "can you do fiery weapon",
    "can u enchant fiery weapon",
    "could you make me fiery weapon",
    "would u craft fiery weapon",
    "how much is fiery weapon",
    "fiery weapon, how much for that",
    "fiery weapon price?",
    "price ? fiery weapon",
    "buying fiery weapon",
    "Buying fiery weapon /w me", -- only a buyer writes it
    "[Buying] fiery weapon",
    "lfg enchanter fiery weapon",
    "searching for enchanter with fiery weapon",
    "seeking an enchanter, fiery weapon",
    "searching for a enchanter fiery weapon",
  })
  expectAll(ns, "profession:" .. ENCH, { "LFG enchanter", "searching for an enchanter", "seeking enchanter" })
  expectAll(ns, "profession:" .. BS, { "LFG bs", "can someone make me a plate belt or plate legs" })
  local result = Fixture.expect(ns, "can someone do fiery weapon", FIERY)
  Assert.equal(Fixture.why(result), "someone+fiery weapon", "the word that asks opens the reasons")
end

-- Bare lines and the ads of crafters stay silent, and so does a word out of its place.
local function testNoRequests()
  local ns = Fixture.load()
  openIndex(ns)
  expectAll(ns, "stop:prefilter", {
    "enchanter",
    "fiery weapon pls",
    "fiery weapon",
    "Enchanter here, fiery weapon, your mats",
    "can i do fiery weapon",
    "can, you do fiery weapon",
  })
  expectAll(ns, "stop:intent", {
    "i can enchant for someone, fiery weapon, tips welcome",
    "Enchanter here, if somebody wants fiery weapon, bring mats",
    "LFG BRD enchanter 58 dps fiery weapon",
    "LFG fiery weapon run", -- the name of no crafter
    "LFG, enchanter with fiery weapon here", -- two thoughts
    "searching, for enchanter fiery weapon",
    "enchanter lfg, fiery weapon", -- not the first word
    "enchanter searching for work, fiery weapon",
    "not buying fiery weapon",
    "best price for fiery weapon",
    "low price, fiery weapon?",
    "fiery weapon, how much, for real",
    "how much fiery weapon",
    "fiery weapon, i can, someone said",
    "there someone does fiery weapon",
    "can you, do fiery weapon",
    "some fiery weapon",
    "can you see my fiery weapon",
    "would you like fiery weapon",
  })
  -- A blocker word wins here too.
  expectAll(ns, "stop:blocker", { "can someone buy fiery weapon, wts", "buying gold, selling fiery weapon", "can someone use fiery weapon? /w me" })
  -- Everyday slot words are no request (.claude/rules/matcher-adjacent-words.md).
  expectAll(
    ns,
    "stop:nomatch",
    { "someone ring me", "can someone give me a hand", "can someone get back to me", "someone, back in 5", "buying portal", "price?" }
  )
end

-- On Forever a request for an enchant nobody knows is silent in these words as well.
local function testCannotMake()
  local ns = Book.open()
  Book.expectAll(ns, {
    { "S", "crusader enchant price?" },
    { "S", "can someone do Enchant Weapon - Crusader?" },
    { "S", "can somebody enchant crusader enchant" },
    { "S", "buying crusader enchant" },
    { "S", "lfg enchanter crusader" },
    { "S", "searching for enchanter crusader" },
    { "S", "seeking enchanter crusader" },
    { "S", "how much is crusader enchant" },
    { "A", "fiery weapon enchant price?" },
    { "A", "buying runecloth bag" },
  })
end

return function()
  testRequests()
  testNoRequests()
  testCannotMake()
  Wow.reset()
end
