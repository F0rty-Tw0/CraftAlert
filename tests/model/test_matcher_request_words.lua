local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- Requests without a word of the settings list (user ruling 2026-12-28): someone, "how much", "price?",
-- "buying" and "LFG enchanter", each only in its place in the line (RequestWords).
local BS, ENCH, TAILOR = Fixture.BS, Fixture.ENCH, Fixture.TAILOR
local FIERY = "item:enchant weapon - fiery weapon"

-- intentWords: the player's list, when it is not the default one.
local function openIndex(ns, intentWords)
  Fixture.itemIndex(ns, function(db)
    db.settings.intentWords = intentWords or db.settings.intentWords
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
    -- The customer's own mats or wish, no offer.
    "someone want to do fiery weapon",
    "anybody want to do fiery weapon for me",
    "can someone use my mats for fiery weapon",
    "would someone like to do fiery weapon",
    -- Pay or mats behind the offer word, then what is to be done with them.
    "someone want 5g for fiery weapon",
    "can someone use these mats to do fiery weapon",
    "someone want easy gold? do me fiery weapon",
    "someone want to buy mats and make me fiery weapon",
    "someone want to get paid for doing fiery weapon",
    "can someone like make me fiery weapon, back in 5",
    "can someone like make me fiery weapon back in 5",
    -- One word between "you" and what they are to do.
    "can you please do fiery weapon",
    "can u pls make me fiery weapon",
    "can you guys do fiery weapon",
    "could you also enchant fiery weapon",
    "can you still do fiery weapon",
    "can u plz do fiery weapon",
    -- "Does" asks as "can" does, and so does a greeting or a "please" before a craft verb.
    "does someone do fiery weapon",
    "does somebody here do fiery weapon",
    "does anybody have fiery weapon",
    "hey someone do fiery weapon on my sword pls",
    "hey, someone make me fiery weapon",
    "hello somebody make me fiery weapon please",
    "pls someone do fiery weapon",
    "yo anybody pls do fiery weapon",
    "hey someone do fiery weapon, back in 5",
    "hey someone do fiery weapon back in 5",
    -- A customer's "make me" with a bid or a favor behind it.
    "someone want easy gold? do me a favor and craft fiery weapon",
    "someone want easy gold? fiery weapon, enchant me, offer 5g",
    "someone make me an offer for fiery weapon",
    -- Only a buyer writes these either, so "/w me" is no ad.
    "can someone do fiery weapon /w me",
    "is there anybody with fiery weapon /w me",
    "can you do fiery weapon /w me",
    "someone do fiery weapon /w me",
    "Someone make me fiery weapon /w me",
    "someone please do fiery weapon /w me",
    "someone pls make me fiery weapon /w me",
    "hey someone do fiery weapon /w me",
    "How much is fiery weapon? /w me",
    "how much for fiery weapon /w me",
    "searching for enchanter with fiery weapon /w me",
    "lfg enchanter fiery weapon /w me",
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
    "can, you do fiery weapon, got some mats", -- "some" takes it past the prefilter
    "can you, do fiery weapon",
    "can you, please do fiery weapon",
    "can you please, do fiery weapon",
    "can you hand me fiery weapon",
    "some fiery weapon",
    "can you see my fiery weapon",
    "would you like fiery weapon",
    -- A crafter's offer.
    "Someone want fiery weapon? i am enchanter",
    "somebody wants fiery weapon?",
    "Can someone use fiery weapon? i do it free",
    "can someone use fiery weapon? /w me",
    "Would someone like fiery weapon? /w me",
    "Someone want to buy fiery weapon? 2g each",
    "would someone like to buy fiery weapon",
    "someone want fiery weapon? i have mats, just tip",
    "somebody want fiery weapon? pay the mats, i craft",
    "someone want fiery weapon? i want to do it for skill",
    "someone want me to do fiery weapon",
    "someone want? 5g fiery weapon",
    "someone want fiery weapon? i craft, me or my alt", -- two thoughts, no "craft me"
    "someone want fiery weapon? make me an offer",
    "someone want fiery weapon? make me a offer, back in 5",
    "somebody wants fiery weapon make me offer",
    "anybody want fiery weapon? make me offers",
    "can someone use fiery weapon, make me an offer /w me",
    "does someone want fiery weapon",
    "does anybody want to buy fiery weapon",
    -- A greeting before "someone" who is asked for nothing.
    "hi somebody told me fiery weapon is good",
    "yo someone sells fiery weapon",
    "hey anybody can do fiery weapon",
    "hey someone, do fiery weapon",
    "hey someone pls, do fiery weapon",
    "hey someone want fiery weapon? /w me",
    "well someone do fiery weapon",
  })
  -- A blocker word wins here too.
  expectAll(ns, "stop:blocker", {
    "can someone buy fiery weapon, wts",
    "buying gold, selling fiery weapon",
    "someone, do fiery weapon /w me",
    "someone, please do fiery weapon /w me",
    "someone please, do fiery weapon /w me",
    "someone please want fiery weapon /w me",
    "someone here with fiery weapon /w me", -- crafters write these two as well
    "fiery weapon price? /w me",
    "enchanter here, someone need fiery weapon /w me",
  })
  -- Everyday slot words are no request (.claude/rules/matcher-adjacent-words.md).
  expectAll(
    ns,
    "stop:nomatch",
    { "someone ring me", "can someone give me a hand", "can someone get back to me", "someone, back in 5", "buying portal", "price?" }
  )
end

-- The same requests with another list of intent words: one without "any", which "anybody" does not need, and one
-- with "buying", which is a buyer's first word there as well.
local function testOtherLists()
  local ns = Fixture.load()
  openIndex(ns, { "suche", "brauche" })
  expectAll(ns, FIERY, { "anybody with fiery weapon?", "can anybody do fiery weapon", "suche fiery weapon" })
  openIndex(ns, { "wtb", "buying" })
  expectAll(ns, FIERY, { "buying fiery weapon /w me", "buying fiery weapon" })
  expectAll(ns, "stop:blocker", { "enchanter here buying mats, fiery weapon /w me" })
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
  testOtherLists()
  testCannotMake()
  Wow.reset()
end
