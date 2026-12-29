local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- The words and numbers the user approved on 2026-12-27 (spec 2026-12-27-cannot-make 7.3): "crit",
-- percentages, "pm", "price", "riding", and spell power against spell damage only.
-- "A": the line alerts, "S": it stops with cannotMake.
local ENCH = Fixture.ENCH
local SHIELD_CRIT, RIDING, SUBTLETY = 1220623, 13947, 25084
local start, expectAll = Book.open, Book.expectAll

local function knows(id, muted)
  return function(crafter, db)
    crafter.recipes[id] = { name = db.catalog[ENCH].names[id], prof = ENCH, muted = muted }
  end
end

local function textOf(id, text)
  return function(_, db)
    db.catalog[ENCH].texts[id] = text
  end
end

local function testCrit()
  expectAll(start(), {
    { "S", "LF shield crit enchant" },
    { "S", "LF enchanter crit to shield, back in 5" },
    { "A", "LF enchanter crit back" },
    { "A", "LF enchanter crit, back" },
    { "A", "LF enchanter crit to weapon" }, -- no such recipe
  })
  expectAll(start(knows(SHIELD_CRIT)), { { "A", "LF shield crit enchant" } })
end

local function testPercentages()
  local crusaderLink = "|Henchant:20034|h[Enchanting: Enchant Weapon - Crusader]|h"
  expectAll(start(), {
    { "S", "LF 1% shield crit enchant" },
    { "S", "LF enchanter 1% crit to shield" },
    { "S", "LF enchanter shield crit 1%" },
    { "S", "LF enchanter +1% crit shield" },
    { "S", "LF enchanter 1% dodge cloak" },
    { "S", "LF enchanter 2% threat, 1% dodge" },
    { "S", "LF enchanter crusader and 1% dodge" },
    { "A", "LF 2% shield crit enchant" },
    { "A", "LF enchanter 2% threat, 3% dodge" }, -- each one needs its match
    { "A", "LF enchanter 8% speed boots" }, -- known
    { "A", "LF enchanter 1%" },
    { "A", "LF enchanter crusader 1%" },
    { "A", "LF enchanter 30 sp 1%" }, -- a want by amount has no percentage
    { "A", "LF enchanter ~1% dodge" },
    { "A", "LF enchanter .1% dodge" },
    { "A", "LF enchanter 0.1% dodge" },
    { "A", "LF enchanter dodge, tip 1%" },
    { "S", "LF enchanter dodge " .. crusaderLink },
    { "A", "LF enchanter 1% dodge " .. crusaderLink },
    -- "and" asks for something else of 1% here, as in "crusader and 5g for 2h".
    { "A", "LF enchanter 1% dodge and 1% cloak enchant" },
    -- The number of a stat or of a phrase is no percentage.
    { "S", "LF enchanter dodge, back in 1" },
    { "A", "LF enchanter dodge, back in 1%" },
    { "S", "LF enchanter int 22 to weapon" },
    { "A", "LF enchanter int 22% to weapon" },
  })
  expectAll(start(knows(SHIELD_CRIT)), { { "A", "LF 1% shield crit enchant" } })
  for _, text in ipairs({ false, "Permanently enchant a Shield to add $% critical strike chance." }) do
    expectAll(start(textOf(SHIELD_CRIT, text or nil)), {
      { "A", "LF 1% shield crit enchant" },
      { "S", "LF shield crit enchant" },
    })
  end
end

-- Less threat is Cloak - Subtlety, which is known here; Gloves - Threat (+2%) is not.
local function testMinus()
  expectAll(start(knows(SUBTLETY)), {
    { "S", "LF enchanter 2% threat" },
    { "S", "LF enchanter +2% threat" },
    { "S", "LF enchanter threat 2%" },
    { "A", "LF enchanter -2% threat" },
    { "A", "LF enchanter threat -2%" },
    { "A", "LF -2% threat enchant" },
    { "A", "LF enchanter for -2% threat pst" },
    { "A", "LF enchanter (-2%) threat" },
    { "A", "LF enchanter threat: -2%" },
    { "A", "LF enchanter threat-2%" },
    { "A", "LF enchanter - 2% threat" },
    { "A", "LF enchanter threat - 2%" },
    { "A", "LF enchanter - +2% threat" },
    -- The minus before the name.
    { "A", "LF enchanter -threat 2%" },
    { "A", "LF enchanter 2% -threat" },
    { "A", "LF enchanter 2%-threat" },
    { "A", "LF -threat enchant" },
    -- A hyphen between two words, or with a space on both sides, is no minus.
    { "S", "LF enchanter - threat" },
    { "S", "LF Enchant Gloves - Threat" },
    { "S", "LF enchanter gloves - threat 2%" },
    { "S", "LF enchanter gloves-threat" },
    -- A signed percentage is still a percentage where that keeps the alert.
    { "S", "LF enchanter dodge, back in 1" },
    { "A", "LF enchanter dodge, back in -1%" },
  })
end

-- The percentage must be that of the recipe for the slot asked for.
local function testPercentageOfTheSlot()
  expectAll(
    start(nil, {
      { 1, ENCH, "Enchant Shield - Critical Strike", "Add 1% critical strike chance.", false },
      { 2, ENCH, "Enchant Gloves - Critical Strike", "Add 2% critical strike chance.", false },
      { 3, ENCH, "Enchant Cloak - Haste", "Grant 1.5% attack speed.", false },
      { 4, ENCH, "Enchant Weapon - Superior Spirit", "Add 2 to spirit.", false },
    }),
    {
      { "S", "LF enchanter 1% crit shield" },
      { "A", "LF enchanter 2% crit shield" },
      { "S", "LF enchanter 2% crit gloves" },
      { "S", "LF enchanter 2% crit" },
      { "A", "LF enchanter 3% crit" },
      { "S", "LF enchanter haste" },
      { "A", "LF enchanter 5% haste" },
      { "A", "LF enchanter 1% haste" },
      { "S", "LF enchanter spirit 2, crit" },
      { "A", "LF enchanter spirit 2% crit" }, -- the 2% is the crit's, so "spirit" is unexplained
    }
  )
end

local function testPmAndPrice()
  expectAll(
    start(nil, {
      { 1, ENCH, "Enchant 2H Weapon - Spellblasting", "Permanently enchant a 2H Weapon to add 65 Spell Power.", false },
      { 2, ENCH, "Enchant 2H Weapon - Mighty Spell Power", "Increase damage and healing by up to 55.", true },
    }),
    { { "S", "LF Enchant 2H Weapon - Spellblasting pm with price" } }
  )
  expectAll(start(), {
    { "S", "LF enchanter crusader pm me" },
    { "S", "LF enchanter crusader price" },
    { "A", "LF enchanter for crusader and fiery weapon pm price" },
    { "A", "LF enchanter crusader and pm price for 2h" },
    { "S", "LF enchanter crusader, 22 int to weapon" },
    { "A", "LF enchanter crusader, price 22 int to weapon" }, -- may be a price, as after "tip"
  })
end

-- "lmk how much" asks for nothing, but what stands beside it may.
local function testLetMeKnow()
  expectAll(start(), {
    { "S", "WTB crusader enchant, lmk how much" },
    { "S", "WTB crusader enchant how much?" },
    { "S", "how much for crusader? LF enchanter" },
    { "S", "LF enchanter crusader and lmk how much" },
    { "S", "LF enchanter crusader, let me know how much" },
    { "A", "WTB fiery weapon enchant, lmk how much" }, -- known
    { "A", "WTB crusader enchant, lmk how much for fiery weapon" },
    { "A", "LF enchanter crusader and how much for 2h" },
    { "A", "LF enchanter crusader, lmk what you have" },
    { "A", "LF enchanter crusader, lmk how much for others" },
    { "A", "LF enchanter, lmk how much" }, -- names no want
    { "A", "LF enchanter crusader how much back" },
    { "A", "LF enchanter crusader lmk, ring" },
  })
end

-- "pst offer" asks for nothing, but an offered recipe item is the customer's.
local function testOffer()
  expectAll(start(), {
    { "S", "LF enchanter crusader pst offer" },
    { "S", "LF enchanter crusader, /w me with offer" },
    { "S", "LF enchanter crusader pm offers" },
    { "S", "LF enchanter crusader, offering 50g" },
    { "S", "LF enchanter, offering 50g for crusader" },
    { "A", "LF enchanter fiery weapon, offering 50g" }, -- known
    { "A", "LF enchanter crusader, offer for fiery weapon" }, -- known
    { "A", "LF enchanter crusader, best offer" },
    { "A", "LF enchanter, pst offer" }, -- names no want
    { "A", "LF enchanter crusader offer, ring" },
  })
end

local function testRiding()
  expectAll(start(), {
    { "S", "lf enchanter riding gloves" },
    { "S", "lf enchanter for riding gloves" },
    { "S", "lf enchanter riding skill gloves" },
    { "S", "lf enchanter riding" },
    { "A", "lf enchanter riding boots" },
    { "A", "lf enchanter riding back" },
  })
  expectAll(start(knows(RIDING)), {
    { "A", "lf enchanter riding gloves" },
    { "A", "lf enchanter riding" },
  })
  expectAll(start(knows(RIDING, true)), { { "S", "lf enchanter riding gloves" } })
end

local HEALING_24 =
  "Permanently enchant bracers to increase the effects of your healing spells by up to 24 and the effects of your damage spells by up to 8."

-- What Bracer - Healing Power answers: 8 spell damage, 24 healing.
local function testSpellPower()
  local function bracers(text)
    return start(nil, {
      { 1, ENCH, "Enchant Bracer - Greater Spellpower", "Permanently enchant Bracers to add 16 to spell power.", false },
      { 2, ENCH, "Enchant Bracer - Arcana", "Permanently enchant Bracers to add 8 to spell power.", false },
      { 3, ENCH, "Enchant Bracer - Mending", "Permanently enchant Bracers to increase healing by up to 24.", false },
      { 4, ENCH, "Enchant Bracer - Healing Power", text, true },
    })
  end
  expectAll(bracers(HEALING_24), {
    { "S", "LF enchanter in UC for +16 spellpower on bracer" },
    { "S", "LF enchanter +16 spellpower" },
    { "S", "LF Enchanter with Enchant Bracer - Greater Spellpower" },
    { "S", "LF enchanter |Henchant:1|h[Enchanting: Enchant Bracer - Greater Spellpower]|h" },
    { "A", "LF enchanter 8 sp bracer" },
    { "A", "LF enchanter 24 healing bracer" },
  })
  -- A text that cannot be split counts all its numbers.
  expectAll(bracers("Increase healing and damage by up to 24 and 8."), {
    { "A", "LF enchanter 8 sp bracer" },
    { "A", "LF enchanter 24 healing bracer" },
    { "S", "LF enchanter +16 spellpower bracer" },
    { "S", "LF Enchanter with Enchant Bracer - Greater Spellpower" },
  })
  expectAll(start(), { { "S", "LF enchanter 30 sp 2h weapon" } }) -- 2H Mighty Spell Power gives 55 of both
  -- Only a name with "spell power" asks for spell power: healing answers this one.
  expectAll(
    start(nil, {
      { 1, ENCH, "Enchant Bracer - Mending", "Increase healing by up to 24 and spell damage by up to 8.", false },
      { 2, ENCH, "Enchant Bracer - Renewal", "Increase healing by up to 24.", true },
    }),
    { { "A", "LF Enchant Bracer - Mending" } }
  )
end

-- The spell power enchants whose one number is for damage and healing both, as public recipe texts.
-- Only the 4 and 34 spell damage of the known healing enchants count against them.
local function testSpellPowerWithHealing()
  local NECK, TWO_HAND = 1249057, 1248607
  local neckLink = "LF enchanter |Henchant:1249057|h[Enchanting: Enchant Necklace - Spell Power]|h"
  local twoHandLink = "LF enchanter |Henchant:1248607|h[Enchanting: Enchant 2H Weapon - Mighty Spell Power]|h"
  local function book(knowsSpellPower)
    return start(nil, {
      { NECK, ENCH, "Enchant Necklace - Spell Power", "Increase spell damage and healing by up to 6.", knowsSpellPower },
      { TWO_HAND, ENCH, "Enchant 2H Weapon - Mighty Spell Power", "Increase damage and healing by up to 55.", knowsSpellPower },
      { 1249058, ENCH, "Enchant Necklace - Healing Power", "Increase healing by up to 6 and spell damage by up to 4.", true },
      { 1248636, ENCH, "Enchant 2H Weapon - Mighty Healing Power", "Increase healing by up to 55 and damage by up to 34.", true },
      { 22750, ENCH, "Enchant Weapon - Healing Power", "Add up to 55 points of healing to healing spells.", false },
      { 5, ENCH, "Enchant Weapon - Crusader", false, false },
    })
  end
  local requests = {
    "LF Enchant Necklace - Spell Power",
    "LF enchanter spell power necklace",
    "LF enchanter 6 sp necklace",
    neckLink,
    "LF Enchant 2H Weapon - Mighty Spell Power",
    "LF enchanter mighty spell power 2h",
    "LF enchanter 55 sp 2h",
    twoHandLink,
  }
  for answer, ns in pairs({ S = book(false), A = book(true) }) do
    for _, line in ipairs(requests) do
      expectAll(ns, { { answer, line } })
    end
    -- Requests for healing: the known healing enchants answer them.
    expectAll(ns, {
      { "S", "LF enchanter crusader" },
      { "A", "LF enchanter 6 healing necklace" },
      { "A", "LF enchanter 55 healing 2h" },
      { "A", "LF enchanter 55 healing" },
    })
  end
end

return function()
  testCrit()
  testPercentages()
  testMinus()
  testPercentageOfTheSlot()
  testPmAndPrice()
  testLetMeKnow()
  testOffer()
  testRiding()
  testSpellPower()
  testSpellPowerWithHealing()
  Wow.reset()
end
