local Wow = require("tests.helpers.wow")
local Assert = require("tests.helpers.assert")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- Misspelled slot, stat, rank and craft words of the real chat log read like the right spelling
-- (Slang.misspelled, user ruling 2026-12-28), with the punctuation around them in its place.
local ENCH = Fixture.ENCH

local ROWS = {
  { 1, ENCH, "Enchant Cloak - Agility", "Permanently enchant a Cloak to add 5 to agility.", true },
  { 2, ENCH, "Enchant Shield - Greater Stamina", "Permanently enchant a shield to give +9 Stamina.", true },
  { 3, ENCH, "Enchant Shield - Excellent Stamina", "Permanently enchant a Shield to add 12 to stamina.", false },
  { 4, ENCH, "Enchant Chest - Major Intellect", "Permanently enchant a piece of chest armor to give +10 Intellect.", false },
  {
    5,
    ENCH,
    "Enchant Chest - Minor Intellect",
    "Permanently enchant a piece of chest armor so that it increases the Intellect of the wearer by 2.",
    true,
  },
  { 6, ENCH, "Enchant 2H Weapon - Impact", "Permanently enchant a two-handed melee weapon to do +5 damage.", true },
  { 7, ENCH, "Enchant 2H Weapon - Greater Impact", "Permanently enchant a two-handed melee weapon to do +7 damage.", true },
  { 8, ENCH, "Enchant Necklace - Healing Power", "Permanently enchant a necklace to increase healing by up to 12.", true },
  { 9, ENCH, "Enchant Necklace - Agility", "Permanently enchant a necklace to increase Agility by 5.", true },
  { 10, ENCH, "Enchant Weapon - Crusader", "Permanently enchant a melee weapon so that it heals for 100.", false },
}

return function()
  local ns = Book.open(nil, ROWS)
  local function expect(line, outcome)
    Fixture.expect(ns, line, outcome)
  end
  local CLOAK = "item:enchant cloak - agility"
  for _, line in ipairs({
    "LF +5agi cloack",
    "LF +5agi cloack, my mats",
    "LF cloack, +5 agi",
    "LF cloack: +5agi",
    "LF cloack +5 agi",
    "LF agility on cloack, back in 5",
    "LF agility on cloack back in 5",
    "LF agi CLOACK!",
  }) do
    expect(line, CLOAK)
  end
  -- With a count or a price written against it.
  expect("LF 5 agi cloackx2", CLOAK)
  expect("LF 5 agi cloack5g", CLOAK)
  expect("LF 5 agi cloackx2 back in 5", CLOAK)
  expect("LF ENCH 12 STAM for SHIELD!", "stop:cannotMake")
  expect("LF ENCH 12 STAM for SHILED!", "stop:cannotMake")
  expect("LF ENCH 12 STAM for SHILED, my mats", "stop:cannotMake")
  expect("LF ench 9 stam for shiled", "item:enchant shield - greater stamina")
  expect("LF ENCHANT +10 int on chest, my mats", "stop:cannotMake")
  expect("LF ENCHANT +10 Iint on chest, my mats", "stop:cannotMake")
  expect("LF enchant greaater impact, got mats", "item:enchant 2h weapon - greater impact")
  expect("WTB Erchant Necklace - Healing Power", "item:enchant necklace - healing power")
  expect("Lf enchater necklace agility", "item:enchant necklace - agility")
  expect("LF ENCANTHER", "profession:" .. ENCH)
  expect("LF ENCANTHER CRUSADER", "stop:cannotMake")
  -- Words one letter away that are words of their own stay what they are.
  for _, line in ipairs({ "LF +5agi clock", "LF +5agi croak", "LF +5 agi boats" }) do
    expect(line, "stop:nomatch")
  end
  local meant = { cloack = "cloak", leggeings = "leggings", shiled = "shield" }
  for typed, word in pairs(meant) do
    Assert.equal(ns.Slang.misspelled[typed], word)
    Assert.truthy(ns.Slang.wordSet[word], word)
  end
  for typed in pairs(ns.Slang.misspelled) do
    Assert.falsy(ns.Slang.wordSet[typed], typed)
  end

  -- The words behind a corrected one stay where they are in the line, so punctuation is seen in its place.
  local Tokenizer = ns.Tokenizer
  local count = Tokenizer.Tokenize("lf leggeings, iint +10; cloack")
  Tokenizer.Correct(2, "leggings")
  Tokenizer.Correct(3, "int")
  Tokenizer.Correct(5, "cloak")
  Assert.equal(count, 5)
  Assert.equal(Tokenizer.Normalized(), "lf leggings int 10 cloak")
  local breaks = {}
  for k = 1, count do
    breaks[k] = Tokenizer.BreakBefore(k)
  end
  Assert.same(breaks, { false, false, true, true, true })
  Assert.truthy(Tokenizer.JoinedBefore(4))
  Assert.equal(Tokenizer.SignBefore(4), "+")
  -- A line of nothing but such words is read without a string for each.
  expect("lf " .. string.rep("cloack ", 40), "stop:nomatch")
  Wow.reset()
end
