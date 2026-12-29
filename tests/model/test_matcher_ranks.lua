local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- A rank word that goes with a hit (Constants.rankWords: right before or after it, over gear words
-- alone) must be in the recipe's name: "Superior Deflect bracer" is no Minor Deflect.
local BS, ENCH, LW = Fixture.BS, Fixture.ENCH, Fixture.LW
local ALCH = 171
local character, expect = Fixture.character, Fixture.expect

local function rankIndex(ns)
  local db = Fixture.db(ns)
  local enchants = db.characters["Ench-Realm"].recipes
  enchants[15] = { name = "Enchant Bracer - Minor Deflect", prof = ENCH }
  enchants[16] = { name = "Enchant Gloves - Skinning", prof = ENCH }
  enchants[17] = { name = "Enchant Gloves - Advanced Mining", prof = ENCH }
  enchants[18] = { name = "Enchant Gloves - Herbalism", prof = ENCH }
  enchants[19] = { name = "Enchant Bracer - Greater Strength", prof = ENCH }
  enchants[20] = { name = "Enchant Chest - Superior Stamina", prof = ENCH }
  db.characters["Alch-Realm"] = character({ ALCH }, {
    [51] = { name = "Healing Potion", prof = ALCH },
    [52] = { name = "Greater Mana Potion", prof = ALCH },
  })
  ns.Matcher.SetIndex(Fixture.index(ns, db))
end

local function testRefused()
  local ns = Fixture.load()
  rankIndex(ns)
  expect(ns, "LF Enchanter Superior Deflect bracer", "profession:" .. ENCH)
  expect(ns, "LF Superior Deflect bracer", "stop:nomatch", "no profession named")
  expect(ns, "LF Superior bracer Deflect", "stop:nomatch", "a gear word between")
  expect(ns, "LF Superior Bracer - Deflect", "stop:nomatch", "one hyphen is no break")
  expect(ns, "LF deflect bracer superior", "stop:nomatch", "the rank after the hit")
  expect(ns, "LF superior deflct bracer", "stop:nomatch", "by typo")
  -- Also when the line is read again without its counts.
  for _, line in ipairs({ "LF superior bracers deflect tabardx2", "LF greater bracers deflect, tabardx2" }) do
    expect(ns, line, "stop:nomatch", line)
  end
  local result = assert(expect(ns, "LF superior deflct bracer lionhaert", "item:lionheart helm", "another typo hit"))
  Assert.equal(Fixture.why(result), "lf+lionhaert", "the refused typo is no reason")
  expect(ns, "LF ENchanter with advance skinning", "profession:" .. ENCH)
  expect(ns, "LF Enchant Gloves - Advanced Herbalism", "profession:" .. ENCH, "not Advanced Mining by its rank")
  -- A full name, and the names inside it.
  expect(ns, "LF superior healing potion", "stop:nomatch")
  expect(ns, "LF major green iron boots", "profession:" .. BS, "step 4.4 may name the profession, not the item")
  expect(ns, "LF superior mail boots", "profession:" .. BS, "a rank right before a gear word")
  -- The customer's own character is no request once the rank refused what they did ask for.
  expect(ns, "LF superior deflect bracer for my tailor", "stop:nomatch")
  expect(ns, "LF greater healing potion for my bs alt", "stop:nomatch")
end

-- The rank may follow the name: the recipe filed with the rank in front is the one asked for.
local function testRankAfterName()
  local ns = Fixture.load()
  local db = Fixture.db(ns)
  local enchants = db.characters["Ench-Realm"].recipes
  enchants[21] = { name = "Enchant Cloak - Resistance", prof = ENCH }
  enchants[22] = { name = "Enchant Cloak - Greater Resistance", prof = ENCH }
  db.characters["Alch-Realm"] = character({ ALCH }, {
    [51] = { name = "Healing Potion", prof = ALCH },
    [52] = { name = "Superior Healing Potion", prof = ALCH },
  })
  ns.Matcher.SetIndex(Fixture.index(ns, db))
  expect(ns, "LF greater resistance cloak", "item:enchant cloak - greater resistance")
  expect(ns, "LF resistance greater cloak", "item:enchant cloak - greater resistance")
  expect(ns, "LF healing potion superior", "item:superior healing potion")
  expect(ns, "LF resistance superior cloak", "stop:nomatch", "a rank nobody has")
  expect(ns, "LF healing potion greater", "stop:nomatch", "a rank nobody has")
  -- A second want still finds its rank after one that did not.
  expect(ns, "LF resistance superior cloak, healing potion superior", "item:superior healing potion")
end

-- Two enchants asked for at once are a lead for the enchanter, though no single recipe fits.
local function testTwoEnchants()
  local ns = Fixture.load()
  local db = Fixture.db(ns)
  local enchants = db.characters["Ench-Realm"].recipes
  enchants[21] = { name = "Enchant Boots - Minor Speed", prof = ENCH }
  enchants[22] = { name = "Enchant Bracer - Lesser Deflection", prof = ENCH }
  enchants[23] = { name = "Enchant Boots - Speed", prof = ENCH } -- "speed" alone is another recipe
  enchants[24] = { name = "Enchant Bracer - Deflection", prof = ENCH }
  ns.Matcher.SetIndex(Fixture.index(ns, db))
  expect(ns, "LF minor speed boots", "item:enchant boots - minor speed")
  expect(ns, "LF minor speed boots and lesser deflection bracer", "profession:" .. ENCH)
end

local function testKept()
  local ns = Fixture.load()
  rankIndex(ns)
  expect(ns, "LF minor deflect bracer", "item:enchant bracer - minor deflect")
  expect(ns, "LF deflect bracer", "item:enchant bracer - minor deflect", "no rank word")
  expect(ns, "LF gloves advance mining", "item:enchant gloves - advanced mining", "advance is advanced")
  expect(ns, "LF healing potion", "item:healing potion")
  expect(ns, "LF mana potion", "item:greater mana potion")
  expect(ns, "LF mail boots", "item:green iron boots")
  -- A link names its recipe whatever the line says.
  expect(ns, "LF superior |cffffd000|Henchant:0|h[Healing Potion]|h|r", "item:healing potion")
end

-- Step 4.3: the enchant of the rank asked for, not the best one.
local function testStatSlot()
  local ns = Fixture.load()
  rankIndex(ns)
  expect(ns, "LF stamina to chest", "item:enchant chest - superior stamina")
  expect(ns, "LF greater stamina to chest", "item:enchant chest - greater stamina")
  expect(ns, "LF chest lesser stamina", "item:enchant chest - lesser stamina")
  expect(ns, "LF greater chest stamina", "item:enchant chest - greater stamina")
  expect(ns, "LF superior strength bracer", "stop:nomatch")
  expect(ns, "LF enchanter superior strength bracer", "profession:" .. ENCH)
end

-- Step 4.3 goes on after a stat + slot pair of a rank nobody has: the line may ask for two enchants, and one of
-- them is known. A stat goes with the slot beside it.
local function testSecondPair()
  local ns = Fixture.load()
  local db = Fixture.db(ns)
  local enchants = db.characters["Ench-Realm"].recipes
  enchants[21] = { name = "Enchant Bracer - Superior Agility", prof = ENCH }
  enchants[22] = { name = "Enchant Bracer - Superior Intellect", prof = ENCH }
  enchants[23] = { name = "Enchant Cloak - Lesser Agility", prof = ENCH }
  enchants[24] = { name = "Enchant Bracer - Lesser Strength", prof = ENCH }
  enchants[25] = { name = "Enchant Gloves - Greater Strength", prof = ENCH }
  enchants[26] = { name = "Enchant Shield - Greater Stamina", prof = ENCH }
  ns.Matcher.SetIndex(Fixture.index(ns, db))
  local function rows(outcome, lines)
    for _, line in ipairs(lines) do
      expect(ns, line, outcome)
    end
  end
  rows("item:enchant bracer - superior intellect", {
    "LF greater agility bracer and superior intellect bracer",
    "LF greater agility bracer and 9 int bracer",
    "LF greater agility bracer, 9int bracer",
    "LF superior agility cloak + superior int to my bracers",
    "LF bracer greater agility, superior intellect",
    "LF greater agility bracer and superior intellect bracer, back in 5",
    "LF greater agility bracer and superior intellect bracer back in 5",
  })
  rows("item:enchant bracer - superior agility", {
    "LF subtlety cloak and superior agility bracers",
    "LF cloak and agility bracers",
    "LF cloak, bracers - superior agility",
    "LF cloak + agility bracers",
    "LF cloak, bracers +15 agility",
    "LF cloak and 15 agi bracers",
    "LF cloak, superior agility bracers, head to org",
    "LF cloak superior agility bracers head to org",
  })
  rows("item:enchant cloak - lesser agility", {
    "LF agility cloak and bracers",
    "LF bracers, agility to cloak",
  })
  rows("item:enchant gloves - greater strength", {
    "LF superior strength bracers and greater strength gloves",
    "LF superior strength bracers, greater strength on gloves",
    "LF greater strength bracers and gloves", -- one rank for both
  })
  rows("item:enchant shield - greater stamina", { "LF greater agility bracer, greater stamina shield" })
  rows("item:enchant bracer - lesser strength", { "LF bracer greater strength or lesser strength" })
  -- No pair of the rank asked for: no other rank is offered.
  rows("stop:nomatch", {
    "LF greater agility bracer",
    "LF greater agility bracer, back in 5",
    "LF greater agility bracer back in 5",
    "LF greater agility bracer and superior agility cloak",
    "LF superior strength bracers and superior strength gloves",
  })
end

-- A rank word of another piece, or one across punctuation, says nothing about the hit.
local function testOtherPiece()
  local ns = Fixture.load()
  rankIndex(ns)
  for _, line in ipairs({
    "LF superior mana oil and deflect bracer",
    "LF superior mana oil deflect bracer",
    "LF deflect bracer and superior mana oil",
    "LF deflect bracer superior mana oil",
    "LF deflect bracer, superior tips",
    "LF someone superior, deflect bracer",
    "need major help, deflect bracer",
    "LF deflect bracer, major head ache", -- an everyday word after the rank
  }) do
    expect(ns, line, "item:enchant bracer - minor deflect")
  end
  expect(ns, "LF mail boots, superior tips", "item:green iron boots")
  expect(ns, "LF superior, mail boots", "item:green iron boots")
  expect(ns, "LF plate helm, major head ache", "item:lionheart helm", "head is everyday chat")
  expect(ns, "LF plate helm major head ache", "item:lionheart helm", "head is everyday chat")
end

-- A rank word that starts another request belongs to it, also when nobody here knows that recipe.
local function testNextRequest()
  local ns = Fixture.load()
  rankIndex(ns)
  expect(ns, "WTB healing potion greater stoneshield potion", "item:healing potion")
  expect(ns, "WTB lionheart helm lesser stoneshield potions", "item:lionheart helm")
  expect(ns, "LF lionheart helm minor speed enchant", "item:lionheart helm")
  expect(ns, "LF mongoose mighty rage", "item:enchant weapon - mongoose")
  expect(ns, "LF lionheart helm superior boots", "item:lionheart helm", "a rank and a gear word are a request too")
  expect(ns, "LF lionheart helm superior boots pst", "item:lionheart helm", "also before a polite word")
  expect(ns, "LF lionheart helm superior boots, my mats", "item:lionheart helm", "also before a comma")
  for _, word in ipairs({ "pls", "plz", "please", "pst", "asap", "ty", "thx", "thanks", "and", "anyone?" }) do
    expect(ns, "LF deflect bracer superior " .. word, "stop:nomatch", "a polite word is no request")
  end
  expect(ns, "LF deflect bracer, superior pls", "item:enchant bracer - minor deflect", "a comma before the rank")
  expect(ns, "LF lionheart helm superior, boots", "profession:" .. BS, "a comma after the rank")
  expect(ns, "LF healing potion superior pls", "stop:nomatch", "a polite word is no gear word")
  expect(ns, "LF deflect bracer superior, back in 5", "stop:nomatch", "nor is one after a comma")
end

-- "in advance" is a way to pay, no rank.
local function testInAdvance()
  local ns = Fixture.load()
  rankIndex(ns)
  expect(ns, "can pay in advance for mongoose, LF enchanter", "item:enchant weapon - mongoose")
  expect(ns, "can pay in-advance for mongoose, LF enchanter", "item:enchant weapon - mongoose")
  expect(ns, "LF enchanter hop in, advance skinning", "profession:" .. ENCH, "a comma ends the phrase")
  expect(ns, "LF crafter, pay in advance mail boots", "item:green iron boots")
  expect(ns, "LF someone, pay advance for mongoose", "item:enchant weapon - mongoose")
end

-- The slot word of an enchant refused for its rank is no gear request: a smith who makes boots hears
-- nothing of "superior agility boots".
local function testRefusedSlot()
  local ns = Fixture.load()
  local db = Fixture.db(ns)
  local enchants = db.characters["Ench-Realm"].recipes
  enchants[21] = { name = "Enchant Boots - Minor Speed", prof = ENCH }
  enchants[22] = { name = "Enchant Boots - Lesser Agility", prof = ENCH }
  ns.Matcher.SetIndex(Fixture.index(ns, db))
  expect(ns, "LF mail boots", "item:green iron boots")
  expect(ns, "LF superior speed boots", "stop:nomatch")
  expect(ns, "LF superior boots speed", "stop:nomatch", "the slot before the hit")
  expect(ns, "LF superior agility boots", "stop:nomatch", "step 4.3, stat + slot")
  expect(ns, "LF boots superior agility", "stop:nomatch", "the slot before the rank")
  expect(ns, "LF speed superior boots", "stop:nomatch", "the slot after the rank")
  expect(ns, "LF plate helm superior speed", "item:lionheart helm", "no enchant goes on a helm")
  expect(ns, "LF superior speed, mail boots", "item:green iron boots", "a comma parts the two")
  expect(ns, "LF superior speed, superior boots", "profession:" .. BS, "also before a rank word")
  expect(ns, "LF plate helm superior speed boots", "item:lionheart helm", "another piece stays")
  expect(ns, "LF enchanter superior speed boots", "profession:" .. ENCH)
  -- Nor is it a bare "LF crafter", which leads for the sender's armor type (step 4.7).
  Fixture.stubClasses({ W = "WARRIOR" })
  Assert.truthy(ns.Matcher.Match("trade", "LF crafter", "Bob-Realm", "W"))
  Assert.falsy(ns.Matcher.Match("trade", "LF crafter superior agility boots", "Bob-Realm", "W"))
  Assert.falsy(ns.Matcher.Match("trade", "LF crafter superior speed boots", "Bob-Realm", "W"))
end

-- A rank word is no alias by itself.
local function testNoRankAlias()
  local ns = Fixture.load()
  local db = ns.Defaults.Db()
  db.characters["Lw-Realm"] = character({ LW }, {
    [1] = { name = "Advanced Hide Kit", prof = LW },
    [2] = { name = "Mighty Scale Wrap", prof = LW },
  })
  local index = ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" })
  for _, list in pairs(index.nameIndex) do
    for _, record in ipairs(list) do
      Assert.truthy(record.phrase ~= "advanced" and record.phrase ~= "mighty", record.phrase)
    end
  end
end

return function()
  testRefused()
  testRankAfterName()
  testTwoEnchants()
  testKept()
  testStatSlot()
  testSecondPair()
  testOtherPiece()
  testNextRequest()
  testInAdvance()
  testRefusedSlot()
  testNoRankAlias()
  Wow.reset()
end
