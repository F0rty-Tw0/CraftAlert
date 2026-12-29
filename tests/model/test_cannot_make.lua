local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

-- CannotMake.Judge through Matcher.Match (spec 2026-12-27-cannot-make 6.5, 7), on the book of
-- tests/fixtures/forever_book.lua. "A": the line alerts, "S": it stops with cannotMake.
local ENCH = Fixture.ENCH
local RUNECLOTH_BAG, FIERY, SHIELD_STAMINA = 18405, 13898, 20017
local SPELL_POWER, MIGHTY_SPELL_POWER = 22749, 1248607 -- +30 on "Weapon", nobody knows it; +55 on "2H Weapon", known

local start, answer, expectAll = Book.open, Book.answer, Book.expectAll

-- Lines of the critic's set that spec 7.4 accepts as silent, or whose "alert" label was wrong
-- (Flame Gloves, Shadow Hood and Cloak - Agility are real recipes the crafter lacks).
local ACCEPTED = {
  ["LF enchanter to enchant my weapon, would pay for crusader"] = true,
  ["LF enchanter can enchant my 2h, crusader"] = true,
  ["LF enchanter paying 5g for crusader mats"] = true,
  ["LF enchanter crusader and riding skill"] = true,
  ["LF enchanter to enchant for me and crusader"] = true,
  ["LF enchanter crusader for me. enchant my weapon"] = true,
  ["LF tailor flame gloves"] = true,
  ["LF tailor shadow hood"] = true,
  ["LF enchanter 5 agi cloak"] = true,
}
-- Lines that alert without a lookup, by wanted result, and how many silent ones may still alert.
local LIMITS = {
  shared = { A = 236, S = 162, alerting = 21 },
  holdout = { A = 36, S = 25, alerting = 9 },
  blind = { A = 20, S = 15, alerting = 1 },
  critic = { A = 116, S = 31, alerting = 6 },
}

local function testLineSets()
  local ns, index = start()
  local lookup, counts = index.cannot, {}
  for _, row in ipairs(require("tests.fixtures.cannot_make_lines")) do
    local set, wanted, line = unpack(row)
    local count = counts[set] or { A = 0, S = 0, alerting = 0 }
    counts[set] = count
    index.cannot = nil
    local alertedBefore = answer(ns, line) == "A"
    index.cannot = lookup
    if alertedBefore then
      count[wanted] = count[wanted] + 1
      local got = answer(ns, line)
      if wanted == "A" and not ACCEPTED[line] then
        Assert.equal(got, "A", "a good request went silent: " .. line)
      elseif wanted == "S" and got == "A" then
        count.alerting = count.alerting + 1
      end
    end
  end
  for set, limit in pairs(LIMITS) do
    Assert.same({ counts[set].A, counts[set].S }, { limit.A, limit.S }, set .. ": lines that alert today")
    Assert.truthy(counts[set].alerting <= limit.alerting, set .. ": still alerting " .. counts[set].alerting)
  end
end

-- One request per known recipe, in five shapes: none may go silent.
local function testEveryKnownRecipe()
  local ns = start()
  local asked = 0
  for _, row in ipairs(require("tests.fixtures.forever_book")) do
    local prof, name, known = row[2], tostring(row[3]), row[5]
    if known then
      local crafter = prof == ENCH and "LF enchanter " or "LF tailor "
      local suffix = string.match(name, " %- (.+)$") or name
      for _, line in ipairs({
        crafter .. name,
        crafter .. suffix,
        crafter .. "for " .. string.lower(suffix) .. " pst",
        "LF " .. name,
        crafter .. suffix .. " my mats",
      }) do
        Assert.truthy(answer(ns, line) ~= "S", line)
        asked = asked + 1
      end
    end
  end
  Assert.equal(asked, 24 * 5)
end

-- Spec 7.3, the table of wants: each row without and with a known enchant that gives the same or more.
local function testWants()
  local ns = start()
  expectAll(ns, {
    { "S", "LF enchanter greater agility bracer" }, -- the known Superior Agility is another rank and amount
    { "A", "LF enchanter superior agility bracer" },
    { "A", "LF enchanter agility bracer" },
    { "S", "LF enchanter superior strength bracer" },
    { "S", "LF enchanter greater agility" },
    { "S", "LF enchanter superior defense" },
    { "S", "LF enchanter 30 sp to weapon" }, -- the known +55 is for two-handers
    { "S", "lf enchanter with 30sp on weapon" },
    { "S", "LF Enchant Weapon Spell Power" },
    { "S", "LF Enchant Weapon - Spell Power" },
    { "S", "LF enchanter weapon spell power" },
    { "A", "LF Enchant 2H Weapon Spell Power" },
    { "A", "LF Enchant Weapon Spell Power for my staff" },
    { "S", "LF enchanter 30 sp to weapon 2h" },
    { "S", "LF enchanter 30 sp to 2h weapon" },
    { "A", "LF enchanter spell power" }, -- no slot named
    { "S", "LF enchanter |cffffd000|Henchant:22749|h[Enchanting: Enchant Weapon - Spell Power]|h|r" },
    { "S", "LF enchanter 22 int to weapon" },
    { "S", "LF enchanter 30 sp" }, -- +55 is for another slot
    { "A", "LF enchanter 9 int" }, -- Bracer - Superior Intellect gives exactly that
    { "A", "LF enchanter 77 sp" }, -- no text gives that amount
    { "A", "LF tailor 30 sp" }, -- amounts are for Enchanting only
    { "S", "LF enchanter |cffffd000|Henchant:1248500|h[Enchanting: Enchant Bracer - Greater Agility]|h|r" },
    { "S", "LF enchanter |cffffd000|Henchant:20034|h[Enchanting: Enchant Weapon - Crusader]|h|r" },
    { "S", "LF tailor |cffa335ee|Hitem:14155::::::::60:::::|h[Mooncloth Bag]|h|r" },
    { "S", "LF enchanter +30sp 1h" },
    { "S", "LF enchanter spell power +30 1h" },
    { "A", "LF enchanter 30 1h sp" }, -- the stat is not next to its number
  })
  expectAll(
    start(function(crafter)
      crafter.recipes[1248599] = nil
    end),
    { { "S", "LF enchanter greater agility bracer" }, { "S", "LF enchanter greater agility" } }
  )
end

-- The item that teaches a recipe ("Formula: ...", "Pattern: ..."), linked or typed, asks for the recipe:
-- judged as a link to the recipe itself (user complaint 2026-12-28).
local function testRecipeItems()
  local function item(name)
    return "|cff1eff00|Hitem:22555::::::::60:::::|h[" .. name .. "]|h|r"
  end
  local ns = start()
  expectAll(ns, {
    { "S", "LF enchanter who got " .. item("Formula: Enchant Weapon - Spell Power") },
    { "S", "LF enchanter who got [Formula: Enchant Weapon - Spell Power]" },
    { "S", "LF enchanter " .. item("Formula: Enchant Weapon - Crusader") .. " have mats" },
    { "S", "LF tailor " .. item("Pattern: Mooncloth Bag") },
    { "S", "LF tailor who has pattern: mooncloth bag" },
    { "A", "LF enchanter " .. item("Formula: Enchant Weapon - Fiery Weapon") }, -- known
    { "A", "LF enchanter who got [Formula: Enchant Weapon - Fiery Weapon]" },
    { "S", "LF enchanter " .. item("Formula: Enchant Bracer - Greater Agility") }, -- only a better one is known
    { "A", "LF tailor " .. item("Pattern: Runecloth Bag") }, -- known
    { "A", "LF tailor " .. item("Formula: Enchant Weapon - Crusader") }, -- another profession's
    { "A", "LF enchanter " .. item("Formula: Enchant Weapon - Nobody Listed It") },
    { "A", "LF enchanter " .. item("Formula: Enchant Weapon - Crusader") .. item("Formula: Enchant Weapon - Fiery Weapon") },
    { "A", "LF enchanter " .. item("Formula: Enchant Weapon - Spell Power") .. " for my staff" }, -- a known one fits a staff
    { "A", "LF enchanter, have " .. item("Formula: Enchant Weapon - Crusader") }, -- may offer it
    { "A", "LF enchanter, have formula crusader" },
    { "A", "LF enchanter to learn " .. item("Formula: Enchant Weapon - Crusader") },
    { "A", "LF enchanter with a formula" },
    { "A", "LF enchanter crusader formula" }, -- the word after the name: no item name
    { "A", "LF enchanter crusader formula pls" },
    { "A", "LF enchanter formula for crusader" },
    { "S", "im looking for an enchanter who has the " .. item("Formula: Enchant Weapon - Crusader") .. ", tip 10g" },
    { "S", "LF enchanter with " .. item("Formula: Enchant Weapon - Crusader") .. ", my mats" },
    { "S", "LF enchanter " .. item("Formula: Enchant Weapon - Crusader") .. ", mats ready" },
    { "S", "LF enchanter with " .. item("Formula: Enchant Weapon - Crusader") .. ", my own mats" },
    { "S", "any enchanter with " .. item("Formula: Enchant Weapon - Crusader") .. ", my materials" },
    { "S", "LF enchanter crusader, mats, ready" }, -- names no item, and the line before it did
    { "A", "LF enchanter " .. item("Crusader Enchant Weapon - Spell Power") }, -- its first word is no recipe word
  })
  for _, word in ipairs({ "recipe", "plans", "schematic", "design", "manual" }) do
    expectAll(ns, { { "S", "LF tailor " .. word .. ": mooncloth bag" } })
  end
  -- The customer may hold or give the item: whoever learns it can serve them.
  local crusader = item("Formula: Enchant Weapon - Crusader")
  for _, line in ipairs({
    "LF enchanter, i have the %s, tip 10g",
    "LF enchanter, have my %s",
    "LF enchanter, %s provided, tip 10g",
    "LF enchanter, my %s",
    "LF enchanter, mats and %s provided",
    "LF enchanter, all mats and %s supplied",
    "LF enchanter have mats and %s",
    "LF enchanter have mats + %s",
    "LF enchanter, own mats %s ready",
    "LF enchanter, i can provide %s",
    "LF enchanter crusader, %s provided",
    "LF enchanter tipping %s",
    "LF enchanter, i offer %s",
    "LF enchanter offering %s",
    "LF enchanter %s here",
    "any enchanter want %s? 20g",
    "any enchanters? free %s",
    "LF enchanter, my mats, my %s",
    "LF enchanter, my %s, mats ready", -- the word behind the item belongs to no word before it
    "LF enchanter, i have my %s, mats ready",
    "LF enchanter, my %s, own mats",
    "LF enchanter, tip %s 10g",
    "LF enchanter pls whisper u, got the %s", -- "u" asks nobody across the comma
    "LF enchanter, i can come to you, have the %s",
    "LF enchanter for crusader, have mats, %s", -- the craft is named, so the item may be what they bring
    "LF enchanter crusader with %s",
    "LF enchanter, %s for you",
    "LF enchanter, the %s is for u",
  }) do
    expectAll(ns, {
      { "A", (string.gsub(line, "%%s", crusader)) },
      { "A", (string.gsub(line, "%%s", "formula: enchant weapon - crusader")) },
    })
  end
  for _, word in ipairs({ "provide", "provided", "supplied", "ready", "rdy", "free", "here", "want", "wanting" }) do
    expectAll(ns, { { "A", "LF enchanter, " .. crusader .. " " .. word } })
  end
  for _, word in ipairs({ "tip", "tips", "tipping", "pay", "paying" }) do
    expectAll(ns, { { "A", "LF enchanter " .. word .. " " .. crusader }, { "S", "LF enchanter " .. crusader .. " " .. word .. " 10g" } })
  end
  expectAll(ns, { { "A", "LF tailor " .. item("Pattern: Mooncloth Bag") .. item("Mooncloth Bag") } }) -- craft and item, both linked
  -- The word ends one thought, and the next one is an open request or a want.
  expectAll(ns, {
    { "A", "LF enchanter, with crusader formula, enchant weapon" },
    { "A", "LF enchanter, all mats, crusader formula, enchant weapon" },
    { "A", "LF enchanter have mats, formula, crusader" },
    { "A", "LF tailor mooncloth bag pattern, felcloth bag" },
  })
  -- A second, open request behind the word.
  expectAll(ns, {
    { "A", "LF enchanter crusader or formula enchant weapon" },
    { "A", "LF enchanter crusader / recipe enchant my weapon" },
    { "A", "LF enchanter crusader with any formula enchant weapon" },
  })
  -- Muted is refused like unknown, also as an item.
  ns = start(function(crafter)
    crafter.recipes[FIERY].muted = true
  end)
  expectAll(ns, { { "S", "LF enchanter " .. item("Formula: Enchant Weapon - Fiery Weapon") } })
  -- Two recipes of one name: the item may teach the +5 one, which the known all stats +5 answers.
  for low = 1, 2 do
    local function agility(id, amount)
      return { id, ENCH, "Enchant Bracer - Agility", "Permanently enchant bracers to increase agility by " .. amount .. ".", false }
    end
    local stats = { 3, ENCH, "Enchant Bracer - Greater Stats", "Permanently enchant bracers to increase all stats by 5.", true }
    ns = start(nil, { agility(low, 5), agility(3 - low, 9), stats })
    expectAll(ns, { { "A", "LF enchanter " .. item("Formula: Enchant Bracer - Agility") } })
  end
end

-- Spec 7.3, the slot table: want +9 on `slot`, known +9 under another name on `knownSlot`. A known +12
-- answers none of them.
local function testSlots()
  local function book(unlearned, known, amount)
    return {
      { 1, ENCH, "Enchant " .. unlearned .. " - Superior Spirit", "Permanently enchant it to add 9 to spirit.", false },
      { 2, ENCH, "Enchant " .. known .. " - Excellent Spirit", "Permanently enchant it to add " .. amount .. " to spirit.", true },
      { 3, ENCH, "Enchant Chest - Stamina", "Permanently enchant it to add 5 to stamina.", true },
    }
  end
  for _, case in ipairs({
    -- wanted slot words, the unlearned one's slot, the known one's slot, result
    { "weapon", "Weapon", "2H Weapon", "S" },
    { "weapon", "2H Weapon", "2H Weapon", "A" }, -- only two-handers have it
    { "mace", "Weapon", "2H Weapon", "A" }, -- a mace can be a two-hander
    { "axe", "Weapon", "Off-Hand", "S" },
    { "1h mace", "Weapon", "2H Weapon", "S" },
    { "mace 1h", "Weapon", "2H Weapon", "S" },
    { "2h axe", "Weapon", "2H Weapon", "A" },
    { "weapon, a sword", "Weapon", "2H Weapon", "A" },
    { "sword weapon", "Weapon", "2H Weapon", "A" },
    { "sword", "2H Weapon", "Weapon", "A" },
    { "2h", "Weapon", "2H Weapon", "A" },
    { "staff", "2H Weapon", "Weapon", "A" },
    { "1h", "Weapon", "2H Weapon", "S" },
    { "main hand", "Weapon", "2H Weapon", "S" },
    { "dagger", "Weapon", "Off-Hand", "S" },
    { "1h", "2H Weapon", "Off-Hand", "A" }, -- no unlearned one fits a one-hander
    { "offhand", "Off-Hand", "Shield", "A" },
    { "off-hand", "Off-Hand", "Weapon", "A" },
    { "offhand", "Off-Hand", "2H Weapon", "S" },
    { "shield", "Shield", "Off-Hand", "A" },
    { "shield", "Shield", "Weapon", "S" },
    { "cloak", "Cloak", "Bracer", "S" },
  }) do
    local ns = start(nil, book(case[2], case[3], 9))
    local label = table.concat(case, ", ")
    Assert.equal(answer(ns, "LF enchanter 9 spirit " .. case[1]), case[4], label)
    Assert.equal(answer(ns, "LF enchanter superior spirit " .. case[1]), case[4], label .. " by name")
    if not (case[1] == "1h" and case[2] == "2H Weapon") then -- that one asks for nothing in the book
      ns = start(nil, book(case[2], case[3], 12))
      Assert.equal(answer(ns, "LF enchanter 9 spirit " .. case[1]), "S", label .. ", known +12")
      Assert.equal(answer(ns, "LF enchanter superior spirit " .. case[1]), "S", label .. " by name, known +12")
    end
  end
end

-- An item link in another language is known by its item; the recipes that make it all have to be out of reach.
local function testItemLinksByID()
  local BAG, MOONCLOTH = 14046, 14155
  local function link(item, text)
    return "|cff1eff00|Hitem:" .. item .. "::::|h[" .. text .. "]|h|r"
  end
  local mooncloth = nil
  local function items(crafter, db)
    local list = db.catalog[Fixture.TAILOR]
    list.items = { [RUNECLOTH_BAG] = BAG }
    for id, name in pairs(list.names) do
      if name == "Mooncloth Bag" then
        mooncloth, list.items[id] = id, MOONCLOTH
      end
    end
    Assert.truthy(mooncloth and not crafter.recipes[mooncloth] and crafter.recipes[RUNECLOTH_BAG], "the book")
  end
  expectAll(start(items), {
    { "S", "LF tailor " .. link(MOONCLOTH, "Bolsa de tela lunar") },
    { "S", "LF tailor " .. link(MOONCLOTH, "Mooncloth Bag") },
    { "A", "LF tailor " .. link(BAG, "Bolsa de tela runica") }, -- known
    { "A", "LF tailor " .. link(99, "Bolsa") }, -- in no list
    { "A", "LF enchanter " .. link(MOONCLOTH, "Bolsa de tela lunar") }, -- another profession's
    { "A", "LF tailor " .. link(MOONCLOTH, "Bolsa de tela lunar") .. link(BAG, "Bolsa de tela runica") },
    { "A", "LF tailor " .. link(MOONCLOTH, "Bolsa de tela lunar") .. " and robe" },
  })
  -- Somebody can make the same item by another recipe.
  expectAll(
    start(function(crafter, db)
      items(crafter, db)
      db.catalog[Fixture.TAILOR].items[RUNECLOTH_BAG] = MOONCLOTH
    end),
    { { "A", "LF tailor " .. link(MOONCLOTH, "Bolsa de tela lunar") } }
  )
  -- The crafter's own copy names the item, the saved list only does for the recipe nobody knows.
  expectAll(
    start(function(crafter, db)
      items(crafter, db)
      db.catalog[Fixture.TAILOR].items[RUNECLOTH_BAG] = nil
      crafter.recipes[RUNECLOTH_BAG].item = MOONCLOTH
    end),
    { { "A", "LF tailor " .. link(MOONCLOTH, "Bolsa de tela lunar") } }
  )
  -- A doubt about the profession.
  expectAll(
    start(function(crafter, db)
      items(crafter, db)
      crafter.professions[Fixture.TAILOR].unsure = true
    end),
    { { "A", "LF tailor " .. link(MOONCLOTH, "Bolsa de tela lunar") } }
  )
end

-- Spec 7.1: links the check does not know, a slot next to a full name, long lines, too many wants.
local function testDoubtKeepsTheAlert()
  local crusaderLink = "|Henchant:20034|h[Enchanting: Enchant Weapon - Crusader]|h"
  expectAll(start(), {
    { "S", "LF enchanter crusader" },
    { "A", "LF enchanter crusader |cffa335ee|Hitem:18348::::::::60:::::|h[Quel'Serrar]|h|r" },
    { "A", "LF enchanter crusader |cff71d5ff|Hspell:7418|h[Enchant Bracer - Minor Health]|h|r" }, -- not in the book
    { "A", "LF enchanter crusader |cff71d5ff|Hspell:139|h[Renew]|h|r" },
    { "A", "LF enchanter |cff71d5ff|Hspell:13898|h[Enchant Weapon - Fiery Weapon]|h|r" }, -- known
    { "S", "LF enchanter |cff71d5ff|Hspell:20034|h[Enchant Weapon - Crusader]|h|r" },
    { "A", "LF enchanter crusader |Htrade:Player-1-1:7411:333|h[Enchanting]|h" },
    { "A", "LF enchanter " .. crusaderLink .. " to my 1h" },
    { "S", "LF enchanter brilliant wizard oil" },
    { "A", "LF enchanter brilliant wizard oil for my weapon" },
    { "S", "LF enchanter crusader " .. string.rep("pls ", 21) }, -- 24 words
    { "A", "LF enchanter crusader " .. string.rep("pls ", 22) },
    { "S", "LF enchanter crusader, lifestealing, unholy" },
    { "A", "LF enchanter crusader, lifestealing, unholy, icy chill" },
    { "A", "LF enchanter crusader |cffa335ee|Hitem:18348::::::::60:::::|h[]|h|r" }, -- a link without a name
    { "A", "LF enchanter ~22 int to weapon" },
    { "S", "LF enchanter w/22 int to weapon" },
    { "A", "LF enchanter tipping 22 int to weapon" }, -- may be a price
    { "A", "LF tailor flame gown" }, -- may be short for the known Filigreed Flame Gown
  })
  local rows, links = {}, {}
  for id = 1, 4 do
    rows[id] = { id, ENCH, "Enchant Chest - Proc" .. id, "A proc.", false }
    links[id] = "|Henchant:" .. id .. "|h[Enchanting: Proc" .. id .. "]|h"
  end
  rows[5] = { 5, ENCH, "Enchant Boots - Speed", "A speed.", true }
  local ns = start(nil, rows)
  Assert.equal(answer(ns, "LF enchanter " .. table.concat(links, " ", 1, 3)), "S")
  Assert.equal(answer(ns, "LF enchanter " .. table.concat(links, " ", 1, 4)), "A", "four different wants")
end

-- Spec 7.2: a slot, craft or profession word after "and" or "or" asks for something else, however many
-- words that ask for nothing by themselves stand between.
local function testSecondRequestAfterJoin()
  expectAll(start(), {
    { "A", "LF enchanter crusader and weapon enchant" },
    { "A", "LF enchanter crusader and need weapon enchant" },
    { "A", "LF enchanter crusader and need 2h" },
    { "A", "LF enchanter crusader and wtb 2h" },
    { "A", "LF enchanter crusader and lf weapon enchant" },
    { "A", "LF enchanter crusader and looking for weapon enchant" },
    { "A", "LF enchanter crusader or need enchant weapon" },
    { "A", "LF enchanter crusader or any 2h" },
    { "A", "LF enchanter crusader and need two hand" },
    { "A", "LF enchanter crusader and who has 2h" },
    { "A", "LF enchanter crusader and have mats for 2h" },
    { "A", "LF enchanter crusader and 5g for 2h" },
    { "A", "LF enchanter crusader and 5 gold for weapon enchant" },
    { "A", "LF enchanter crusader and ring me for 2h" },
    { "A", "LF enchanter crusader and enchanter for 2h" },
    { "A", "LF enchanter crusader and need enchanter for 2h" },
    { "S", "LF enchanter crusader and need lifestealing" },
    { "S", "LF enchanter crusader and who has lifestealing" },
    { "S", "LF enchanter crusader and have mats" },
    { "S", "LF enchanter crusader and tip 5g" },
    { "S", "LF enchanter crusader and 22 int to weapon" },
    { "S", "LF enchanter crusader & 22 int to weapon" },
    { "S", "LF enchanter crusader / 22 int to weapon" },
    { "A", "LF enchanter crusader & 2h" },
    -- A slot word that also starts a recipe name nobody can make (Gloves of Spell Mastery, Robe of the Void).
    { "S", "LF enchanter threat" },
    { "A", "LF enchanter threat or gloves enchant" },
    { "A", "LF enchanter threat and need gloves enchant" },
    { "S", "LF enchanter greater stats" },
    { "A", "LF enchanter greater stats or robe enchant" },
  })
  -- The gloves enchant this crafter could make is Agility.
  local gloves = start(nil, {
    { 1, ENCH, "Enchant Gloves - Threat", "Permanently enchant gloves to increase threat from all attacks and spells by 2%.", false },
    { 2, ENCH, "Enchant Gloves - Agility", "Permanently enchant gloves to increase agility by 5.", true },
    { 3, Fixture.TAILOR, "Gloves of Spell Mastery", false, false },
    { 4, Fixture.TAILOR, "Free Spirit Cape", false, false },
  })
  expectAll(gloves, {
    { "S", "LF enchanter threat" },
    { "A", "LF enchanter threat or gloves enchant" },
    { "A", "LF enchanter threat and free gloves enchant" }, -- small talk that starts a name is still small talk
  })
  -- The known Minor Spirit is refused for its rank, so PhraseMatch.HideRefusedSlots hides "weapon".
  local ns = start(nil, {
    { 1, ENCH, "Enchant Weapon - Crusader", "A proc.", false },
    { 2, ENCH, "Enchant Weapon - Superior Spirit", "Permanently enchant it to add 9 to spirit.", false },
    { 3, ENCH, "Enchant Weapon - Minor Spirit", "Permanently enchant it to add 3 to spirit.", true },
  })
  expectAll(ns, {
    { "S", "LF enchanter weapon superior spirit" },
    { "A", "LF enchanter crusader and weapon superior spirit" },
    { "A", "LF enchanter crusader and need weapon superior spirit" },
  })
  -- The same for "2h", which starts with a digit.
  ns = start(nil, {
    { 1, ENCH, "Enchant Weapon - Crusader", "A proc.", false },
    { 2, ENCH, "Enchant 2H Weapon - Superior Spirit", "Permanently enchant it to add 9 to spirit.", false },
    { 3, ENCH, "Enchant 2H Weapon - Minor Spirit", "Permanently enchant it to add 3 to spirit.", true },
  })
  expectAll(ns, {
    { "S", "LF enchanter 2h superior spirit" },
    { "S", "LF enchanter superior spirit 2h" },
    { "A", "LF enchanter minor spirit 2h" },
    { "A", "LF enchanter crusader and 2h superior spirit" },
  })
end

-- Spec 7.1: with two or three wants the one slot of the line may belong to only one of them.
-- Only the exact amount or rank alerts (the user's rule, 2026-12-28), but "7+ agi" asks for more as well.
local function testExactOnly()
  local GREATER_LINK = "|cffffd000|Henchant:3|h[Enchanting: Enchant Bracer - Greater Agility]|h|r"
  local CRUSADER_LINK = "|cffffd000|Henchant:20034|h[Enchanting: Enchant Weapon - Crusader]|h|r"
  local function agility(id, name, amount, known)
    return { id, ENCH, "Enchant " .. name, "Permanently enchant it to increase Agility by " .. amount .. ".", known }
  end
  local rows = {
    agility(1, "Bracer - Superior Agility", 9, true),
    agility(2, "Bracer - Lesser Agility", 4, true),
    agility(3, "Bracer - Greater Agility", 7, false),
    agility(1248497, "Bracer - Agility", 5, false),
    agility(1217203, "Bracer - Agility", 9, false),
    agility(6, "2H Weapon - Agility", 25, true),
    agility(7, "2H Weapon - Lesser Agility", 15, false),
    { 20034, ENCH, "Enchant Weapon - Crusader", "A proc.", false },
  }
  local ns = start(nil, rows)
  expectAll(ns, {
    { "S", "WTB +7 Agi on bracers!" },
    { "S", "LF enchanter +7 agi bracer" },
    { "A", "LF enchanter +9 agi bracer" },
    { "S", "LF enchanter greater agility bracer" },
    { "A", "LF enchanter agility bracer" },
    { "S", "LF enchanter greater agility" },
    { "S", "LF enchanter 7 agi" },
    { "A", "LF enchanter 9 agi" },
    { "S", "LF enchanter " .. GREATER_LINK },
    { "S", "LF enchanter |Henchant:1248497|h[Enchanting: Enchant Bracer - Agility]|h" },
    { "S", "LF 2h lesser agility enchant" },
    { "S", "lf +15 agility 2h weapon ench" },
    { "S", "LF enchanter + 7 agi bracer" },
    { "S", "LF enchanter +7 agil bracer" },
    { "A", "LF enchanter 9agil bracer" },
  })
  for _, line in ipairs({
    "agi 7+ bracer pst",
    "bracer agi 7+",
    "bracer agi 7+ pst",
    "+7 agi+ bracer have mats",
    "+7 agi+ bracer tip 5g",
    "7 agi bracer+ pls",
    "greater agility bracer+ pst",
    "bracer +7 agi+",
    "+7 agi bracer +",
    "7+ agi bracer",
    "7+agi bracer",
    "7+ agil bracer",
    "at least 7 agi bracer",
    "min 7 agi bracer",
    ">7 agi bracer",
    "7 agi or more bracer",
    "7 agi bracer or better",
    "7-9 agi bracer",
    "7/9 agi bracer",
    "best agi bracer",
    GREATER_LINK .. "+ pst",
    "|Henchant:3|h[Enchanting: Enchant Bracer - Greater Agility]|h+ pst",
    "tip 5g " .. GREATER_LINK .. "+ pst",
    GREATER_LINK .. " +",
    "crusader, tip 5+", -- a number without a unit is not understood
  }) do
    Assert.equal(answer(ns, "LF enchanter " .. line), "A", line)
  end
  for _, line in ipairs({
    "crusader, tip 5g+",
    "crusader, tip 5g +",
    "crusader, tip 5 gold+",
    "crusader, back in 5+",
    "w/ " .. CRUSADER_LINK,
    CRUSADER_LINK .. " + " .. GREATER_LINK,
    CRUSADER_LINK .. "+" .. GREATER_LINK,
  }) do
    Assert.equal(answer(ns, "LF enchanter " .. line), "S", line)
  end
  -- Greater Agility on another slot; then Superior Agility without its text.
  rows[#rows + 1] = agility(9, "Gloves - Greater Agility", 15, true)
  expectAll(start(nil, rows), { { "A", "LF enchanter greater agility" }, { "S", "LF enchanter greater agility bracer" } })
  rows[#rows] = nil
  local greaterText = rows[3][4]
  rows[3][4] = false
  expectAll(start(nil, rows), { { "A", "LF enchanter greater agility bracer" } }) -- its own amount is not known yet
  rows[3][4] = greaterText
  rows[1][4] = false
  expectAll(start(nil, rows), {
    { "A", "LF enchanter greater agility bracer" },
    { "A", "LF enchanter +7 agi bracer" },
    { "A", "LF enchanter " .. GREATER_LINK },
    { "S", "LF enchanter greater agility" },
  })
end

-- "crusader +10 stam on chest": Crusader has no chest version, so the slot is the other want's.
local function testSlotOfOneWant()
  local rows = {
    { 1, ENCH, "Enchant Weapon - Crusader", "A proc.", false },
    { 2, ENCH, "Enchant Chest - Major Stamina", "Permanently enchant it to grant +10 Stamina.", false },
    { 3, ENCH, "Enchant Chest - Superior Stamina", "Permanently enchant it to grant +8 Stamina.", true },
    { 4, ENCH, "Enchant Gloves - Agility", "Permanently enchant it to add 5 to agility.", true },
    { 5, ENCH, "Enchant Bracer - Agility", "Permanently enchant it to add 7 to agility.", false },
  }
  expectAll(start(nil, rows), {
    { "S", "lf crusader +10 stam on chest" },
    { "S", "LF enchanter crusader and +10 stam on chest" },
    { "S", "LF enchanter +10 stam on chest and crusader" },
    { "S", "LF enchanter crusader and major stamina chest" },
    { "A", "LF enchanter crusader and +8 stam on chest" }, -- somebody gives that one
    { "A", "LF enchanter crusader on chest" }, -- one want: the slot is its own, and nobody lists it
    { "A", "LF enchanter crusader and agility gloves" },
    { "A", "LF enchanter crusader and +10 stam boots" }, -- no want has a version for boots
    { "A", "LF enchanter crusader and major stamina boots" },
    { "A", "LF enchanter for my weapon, crusader or 10 stam" }, -- an amount may be for any slot
  })
  -- The same +10 under another name, on the slot of the line.
  rows[6] = { 6, ENCH, "Enchant Chest - Greater Stats", "Permanently enchant it to grant +10 to all stats.", true }
  rows[7] = { 7, ENCH, "Enchant Chest - Major Absorption", "A proc.", false }
  expectAll(start(nil, rows), {
    { "A", "LF enchanter crusader and major stamina chest" },
    { "A", "LF enchanter major absorption and major stamina chest" },
    { "S", "LF enchanter crusader and major absorption chest" },
  })
  rows[6], rows[7] = nil, nil
  rows[1][5] = true
  expectAll(start(nil, rows), { { "A", "LF enchanter crusader and +10 stam on chest" }, { "A", "lf crusader +10 stam on chest" } })
end

-- "Superior def to bracer" is Superior Deflection, although a cloak enchant is called Superior Defense: a
-- name that only says a stat is no proof that the slot belongs to the other want.
local function testStatNameOnAnotherSlot()
  local rows = {
    { 1, ENCH, "Enchant Bracer - Superior Strength", "Permanently enchant bracers to increase Strength by 9.", false },
    { 2, ENCH, "Enchant Bracer - Superior Deflection", "Permanently enchant bracers to give +9 defense skill.", true },
    { 3, ENCH, "Enchant Cloak - Superior Defense", "Permanently enchant a cloak to give 70 additional armor.", false },
    { 4, ENCH, "Enchant Weapon - Crusader", "A proc.", false },
    { 5, ENCH, "Enchant Cloak - Subtlety", "Permanently enchant a cloak to decrease threat by 2%.", true },
    { 6, ENCH, "Enchant Gloves - Threat", "Permanently enchant gloves to increase threat by 2%.", false },
    { 7, ENCH, "Enchant Boots - Minor Speed", "Permanently enchant boots to give a slight movement speed increase.", false },
    { 8, ENCH, "Enchant Weapon - Spell Power", "Permanently enchant a Melee Weapon to add up to 30 damage to spells.", false },
    { 9, ENCH, "Enchant Gloves - Greater Strength", "Permanently enchant gloves to increase Strength by 15.", false },
    { 10, ENCH, "Enchant Gloves - Minor Haste", "Permanently enchant gloves to grant a 1% attack speed bonus.", true },
  }
  expectAll(start(nil, rows), {
    { "A", "LF enchanter +9 str and superior def to bracer" },
    { "A", "LF enchanter superior def and +9 str to bracer" },
    { "A", "LF enchanter superior def and threat to cloak" }, -- less threat is Subtlety
    { "A", "LF enchanter 15 str and minor speed to gloves" }, -- Minor Haste
    { "A", "LF enchanter +9 str and spell power to bracer" },
    { "S", "LF enchanter +9 str and crusader to bracer" }, -- no enchant for bracers is like Crusader
    { "S", "LF enchanter +9 str to bracer" },
    { "S", "LF enchanter superior def to cloak" },
  })
end

local function testSlotOfSeveralWants()
  expectAll(start(), {
    -- "weapon" and a hand word apart from it may be two slots.
    { "A", "LF enchanter agility to weapon, crusader to 1h" },
    { "A", "LF enchanter crusader to 1h and agility to weapon" },
    { "A", "LF enchanter spell power weapon, crusader 1h" },
    { "A", "LF enchanter 30 sp to my weapon and crusader to my dagger" },
    { "A", "LF enchanter 15 agi sword, lifestealing dagger" },
    { "A", "LF enchanter 30 sp to 1h weapon, crusader to weapon" },
    { "A", "LF enchanter spell power weapon - 1h crusader" },
    { "A", "LF enchanter 30 sp weapon, 1h crusader" }, -- they stand together, but for the comma
    { "A", "LF enchanter 30 sp to weapon, crusader to 1h weapon" }, -- the last pair does not undo the first
    { "A", "LF enchanter 30 sp to weapon, crusader to weapon 1h" }, -- nor does it in the other order
    { "A", "LF enchanter 15 agi sword or 22 int weapon 1h" },
    { "A", "LF enchanter 15 agi sword, 22 int sword weapon 1h" }, -- a pair that touches keeps the mark
    { "S", "LF enchanter 30 sp and crusader to sword weapon 1h" },
    { "S", "LF enchanter crusader to 1h, lifestealing to 1h weapon" },
    { "S", "LF enchanter 30 sp and crusader to 1h weapon" },
    { "S", "LF enchanter 30 sp and crusader to weapon 1h" },
    { "S", "LF enchanter 30 sp and crusader to one-hand sword" },
    { "S", "LF enchanter crusader to 1h, lifestealing to 1h" },
    { "S", "LF enchanter 30 sp to my weapon, 1h" }, -- one want: both words are about it
    { "S", "LF enchanter for my dagger, my weapon needs 30 sp" },
    -- Each want must be out of reach without the slot as well.
    { "A", "LF enchanter 5 agi, 70 armor cloak" },
    { "A", "LF enchanter superior agility & threat gloves" },
    { "A", "LF enchanter agi & crusader 1h" },
    { "A", "LF enchanter strength and crusader 1h" },
    { "A", "LF enchanter 9 int and 12 spirit offhand" },
    { "S", "LF enchanter 5 agi cloak" },
    { "S", "LF enchanter superior agility gloves" },
    { "S", "LF enchanter agi 1h" },
    { "S", "LF enchanter strength 1h" },
    { "S", "LF enchanter 9 int offhand" },
    { "S", "LF enchanter 22 int and 30 sp 1h" },
    -- The same want named twice may be for two slots.
    { "A", "LF enchanter 30 sp to my weapon and 30 sp to my dagger" },
    { "A", "LF enchanter agility to my weapon and agility to my dagger" },
    { "A", "LF enchanter agi + agility to dagger" },
    { "S", "LF enchanter agility to my dagger" },
    { "S", "LF enchanter 30 sp to my dagger and 30 sp to my dagger" },
    { "S", "LF enchanter crusader pls, crusader to my dagger" },
  })
end

-- Spec 7.2: "&", "+" and "/" count as "and", but for "w/" and the "+" of a number.
local function testSignsJoin()
  expectAll(start(), {
    { "A", "LF enchanter crusader & weapon enchant" },
    { "A", "LF enchanter crusader & 2h" },
    { "A", "LF enchanter crusader/weapon enchant" },
    { "A", "LF enchanter crusader/2h" },
    { "A", "LF enchanter crusader + 2h" },
    { "A", "LF enchanter crusader +2h" },
    { "A", "LF enchanter crusader + two hand" },
    { "A", "LF enchanter crusader +weapon enchant" },
    { "A", "LF enchanter crusader +speed boots" },
    { "A", "LF enchanter crusader +fiery weapon" },
    { "A", "LF enchanter crusader +agility 1h" },
    { "A", "LF enchanter weapon +crusader" },
    { "A", "LF enchanter crusader & need 2h" },
    { "A", "LF enchanter crusader + 5g for 2h" },
    { "A", "LF enchanter crusader / pls / 5g / pst / 2h" },
    { "A", "LF enchanter crusader / pls / lifestealing / pst / 2h" },
    { "A", "LF enchanter crusader / lifestealing / 2h" },
    { "A", "LF enchanter crusader & enchanter for 2h" },
    { "A", "LF enchanter threat & gloves enchant" },
    { "A", "LF enchanter 70 armor & enchant cloak" },
    { "A", "LF enchanter 1% dodge + 1% cloak enchant" },
    { "A", "LF enchanter weapon enchant & crusader" },
    { "A", "LF enchanter 2h/crusader" },
    { "A", "LF enchanter weapon/2h crusader" },
    { "S", "LF enchanter threat & dodge" },
    { "S", "LF enchanter crusader/lifestealing" },
    { "S", "LF enchanter crusader + lifestealing 1h" },
    { "S", "LF enchanter crusader +lifestealing" },
    { "S", "LF enchanter crusader +mats" },
    { "S", "LF enchanter crusader +pst" },
    { "S", "LF enchanter crusader w/ my mats" },
    { "S", "LF enchanter w/ crusader w/ my mats for 1h" },
    { "S", "LF enchanter w/ my mats for 1h, crusader" },
    { "S", "LF enchanter crusader, my mats + 5g tip" },
    { "S", "LF enchanter crusader & tip" },
    { "S", "LF ench/enchanter crusader" }, -- nothing asked for before the sign
    { "S", "LF enchanter +30 sp" },
    { "S", "LF enchanter weapon +22 int" },
    { "S", "LF enchanter 22 int +30 sp 1h" },
    { "S", "LF enchanter dodge +1% cloak" },
  })
end

-- Spec 7.1: "any weapon enchant" and the plural "enchants" ask for whatever the crafter has.
local function testAnyAndPlural()
  expectAll(start(), {
    { "A", "LF enchanter crusader, any weapon enchant" },
    { "A", "LF any weapon enchant, crusader" },
    { "A", "LF enchanter for crusader. any 2h enchant" },
    { "A", "LF enchanter any gloves enchant, threat" },
    { "A", "LF enchanter crusader, any 2h" },
    { "A", "LF enchanter crusader, any two hand" },
    { "A", "LF enchanter crusader, any enchant" },
    { "S", "any enchanter with crusader" },
    { "S", "any enchanters that have crusader" },
    { "S", "LF any crusader enchant" },
    { "S", "any enchanter, weapon crusader" },
    { "A", "need weapon enchants, crusader" },
    { "A", "need enchants for my 2h, crusader" },
    { "A", "WTB enchants, crusader and lifestealing" },
    { "A", "LF crusader enchantments" },
    { "A", "WTB enchnts, crusader and lifestealing" }, -- a typo of it
    { "A", "WTB enchs, crusader and lifestealing" },
    { "S", "need weapon enchant, crusader" },
    { "S", "WTB enchant, crusader and lifestealing" },
    { "S", "need enchanters, crusader and lifestealing" },
    { "S", "need enchaters, crusader and lifestealing" },
  })
end

-- .claude/rules/matcher-adjacent-words.md: punctuation splits a recipe name, a stat, a price, and a
-- stat from its number. The hand pairs and "who has" are in test_matcher_words.lua.
local function testPunctuationSplitsAWant()
  expectAll(start(), {
    { "S", "LF tailor shadow hood" },
    { "A", "LF tailor shadow, hood" },
    { "S", "LF tailor mooncloth bag" },
    { "A", "LF tailor mooncloth, bag" },
    { "S", "LF enchanter sp 30" },
    { "A", "LF enchanter sp, 30" },
    { "S", "LF enchanter spell power 30" },
    { "A", "LF enchanter spell power, 30" },
    { "S", "LF enchanter 30 spell power" },
    { "A", "LF enchanter 30 spell, power" },
    { "S", "LF enchanter 30spell power" },
    { "A", "LF enchanter 30spell, power" },
    { "S", "LF enchanter crusader 5 gold" },
    { "A", "LF enchanter crusader 5, gold" },
    { "S", "LF enchanter sp 30, healing power" },
    { "A", "LF enchanter sp 30 healing power" }, -- the 30 may belong to the healing
  })
end

-- The lead comes from PhraseMatch.DecideSet here, not from a profession word (spec 6.5 point 3).
local function testNameWithoutProfession()
  local ns = start(nil, {
    { 23802, ENCH, "Enchant Bracer - Healing Power", "Permanently enchant bracers to increase healing spells by up to 24.", true },
    { 1249058, ENCH, "Enchant Necklace - Healing Power", "Permanently enchant a necklace to increase healing by up to 11.", true },
    { 22750, ENCH, "Enchant Weapon - Healing Power", "Permanently enchant a weapon to add up to 55 points of healing to healing spells.", false },
  })
  Assert.equal(answer(ns, "lf healing power for my 1h weapon"), "S")
end

local function testMuted()
  local ns = start(function(crafter)
    for _, id in ipairs({ RUNECLOTH_BAG, FIERY, SHIELD_STAMINA }) do
      crafter.recipes[id].muted = true
    end
  end)
  expectAll(ns, {
    { "S", "LF tailor runecloth bag" },
    { "S", "LF enchanter fiery weapon" },
    { "S", "LF enchanter fiery" },
    { "S", "LF enchanter 9 stam shield" },
  })
  expectAll(start(), { { "A", "LF tailor runecloth bag" }, { "A", "LF enchanter fiery weapon" }, { "A", "LF enchanter 9 stam shield" } })
end

local function testDoubtfulProfession()
  local ns = start(function(crafter)
    crafter.professions[ENCH].unsure = true
  end)
  expectAll(ns, { { "A", "LF enchanter crusader" }, { "S", "LF tailor mooncloth bag" } })
end

-- Spec 8, the table "Requests", for Enchanting; Tailoring stays ready, so there is a lookup in each state.
-- "Off" has none: tests/integration/test_bootstrap_forever.lua.
local function testRequestsInEachState()
  local requests = {
    "LF enchanter crusader",
    "LF enchanter |cffffd000|Henchant:20034|h[Enchanting: Enchant Weapon - Crusader]|h|r",
    "LF enchanter 30 sp",
    "LF enchanter 22 int to 2h weapon",
    "LF enchanter 77 sp", -- no text gives that amount
    "LF tailor 30 sp", -- amounts are for Enchanting only
  }
  local function withoutText(id)
    return function(_, db)
      db.catalog[ENCH].texts[id] = nil
    end
  end
  -- { state, its difference from "ready", the answers to the requests in order }
  local cases = {
    {
      "no list",
      function(_, db)
        db.catalog[ENCH] = nil
      end,
      "AAAAAA",
    },
    {
      "a list of another build",
      function(_, db)
        db.catalog[ENCH].build = "1"
      end,
      "AAAAAA",
    },
    {
      "a list of another build, in doubt",
      function(crafter, db)
        db.catalog[ENCH].build, crafter.professions[ENCH].unsure = "1", true
      end,
      "AAAAAA",
    },
    {
      "doubtful",
      function(crafter)
        crafter.professions[ENCH].unsure = true
      end,
      "AAAAAA",
    },
    { "loading, the text asked for", withoutText(SPELL_POWER), "SSASAA" },
    { "loading, the text of a known one that may give more", withoutText(MIGHTY_SPELL_POWER), "SSAAAA" },
    { "ready", nil, "SSSSAA" },
  }
  for _, case in ipairs(cases) do
    local ns, index = start(case[2])
    Assert.truthy(index.cannot, case[1])
    for i, line in ipairs(requests) do
      Assert.equal(answer(ns, line), string.sub(case[3], i, i), case[1] .. ": " .. line)
    end
  end
end

return function()
  testLineSets()
  testEveryKnownRecipe()
  testWants()
  testRecipeItems()
  testSlots()
  testItemLinksByID()
  testDoubtKeepsTheAlert()
  testSecondRequestAfterJoin()
  testExactOnly()
  testSlotOfOneWant()
  testStatNameOnAnotherSlot()
  testSlotOfSeveralWants()
  testSignsJoin()
  testAnyAndPlural()
  testPunctuationSplitsAWant()
  testNameWithoutProfession()
  testMuted()
  testDoubtfulProfession()
  testRequestsInEachState()
  Wow.reset()
end
