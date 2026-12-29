local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- A recipe the player knows but does not listen to (muted, or left out as unbound) still owns its
-- name: a line that writes that name must not alert as another recipe whose alias lies inside it.
-- The recipes carry no item, so only step 4.2 and the typo pass can name one.
local BS, TAILOR, LW, ENCH = Fixture.BS, Fixture.TAILOR, Fixture.LW, Fixture.ENCH
local expect = Fixture.expect

-- The phrases of the blocked names filed in the index, sorted.
local function filedNames(index)
  local filed = {}
  for _, found in pairs(index.phraseKeys) do
    for _, record in ipairs(found.phrase and { found } or found) do
      if record.blocked then
        filed[#filed + 1] = record.phrase
      end
    end
  end
  table.sort(filed)
  return filed
end

-- unlistened: field -> value set on the recipes the player does not listen to.
local function blockedIndex(ns, unlistened)
  local function recipe(name, prof, off)
    local record = { name = name, prof = prof, bind = 1 }
    for field, value in pairs(off and unlistened or {}) do
      record[field] = value
    end
    return record
  end
  local db = ns.Defaults.Db()
  db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, {
    [1] = recipe("Enchanted Runecloth Satchel", TAILOR),
    [2] = recipe("Runecloth Satchel", TAILOR, true),
    [3] = recipe("White Linen Tabard", TAILOR),
    [4] = recipe("White Linen Sash", TAILOR, true),
    [5] = recipe("Mooncloth Circlet", TAILOR),
    [6] = recipe("Heavy Silk Wrap of Dreams", TAILOR, true),
  })
  db.characters["Ench-Realm"] = Fixture.character({ ENCH }, { [7] = recipe("Enchant Weapon - Mongoose", ENCH) })
  db.characters["Smith-Realm"] = Fixture.character({ BS }, {
    [8] = recipe("Lionheart Charm", BS),
    [9] = recipe("Lionheart Plume", BS, true),
  })
  -- Listened to by one character, muted by the other: the name is live.
  db.characters["Lw-Realm"] = Fixture.character({ LW }, { [11] = recipe("Rugged Hide Kit", LW, true) })
  db.characters["Lx-Realm"] = Fixture.character({ LW }, { [11] = recipe("Rugged Hide Kit", LW) })
  local index = ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" })
  ns.Matcher.SetIndex(index)
  return index
end

local function testBlockedNames(unlistened, how)
  local ns = Fixture.load()
  blockedIndex(ns, unlistened)
  local function row(line, outcome)
    expect(ns, line, outcome, how .. ": " .. line)
  end
  -- The short name of the enchanted one: a lead for its profession, never for the item.
  row("WTB Runecloth Satchel", "profession:" .. TAILOR)
  row("LF BS, Runecloth Satchel", "profession:" .. BS) -- another profession is named
  row("LF engineer, Runecloth Satchel", "stop:nomatch") -- and one no character has
  row("LF white linen sash", "stop:nomatch") -- the tabard's "white linen" is only a part of it
  row("LF White-Linen Sash!", "stop:nomatch")
  row("LF lionheart plume, lionheart plume", "stop:nomatch")
  -- The recipes the player listens to keep their full names and aliases.
  row("LF enchanted runecloth satchel", "item:enchanted runecloth satchel")
  row("LF enchanted runecloth", "item:enchanted runecloth satchel")
  row("LF white linen", "item:white linen tabard")
  row("LF white linen tabard", "item:white linen tabard")
  row("LF white linen, sash not needed", "stop:nomatch") -- names read across punctuation, as all do
  row("LF rugged hide kit", "item:rugged hide kit")
  -- A blocked name hides only what lies inside it: neither a shorter nor an equal hit elsewhere.
  row("LF white linen sash and mongoose", "item:enchant weapon - mongoose")
  row("LF mongoose and white linen sash", "item:enchant weapon - mongoose")
  row("LF runecloth satchel or mooncloth circlet", "item:mooncloth circlet")
  row("LF white linen sash or white linen", "item:white linen tabard")
  -- "weapon" lets a one-word alias count; neither step 4.2 nor the typo pass brings it back.
  row("LF lionheart weapon", "item:lionheart charm")
  row("LF lionheart plume weapon", "stop:nomatch")
end

-- The plural of a slot, weapon or bag word completes a one-word alias (§6.2 item 1), so a blocked
-- name written in the plural hides that alias as the singular does.
local function testPluralOfBlockedName()
  local ns = Fixture.load()
  local db = ns.Defaults.Db()
  db.characters["Tai-Realm"] = Fixture.character({ BS }, {
    [1] = { item = 910, name = "Runed Ironclaw Rod", prof = BS },
    [2] = { item = 911, name = "Ironclaw Sword", prof = BS, muted = true },
    [3] = { item = 912, name = "Embersteel Belt", prof = BS, muted = true },
    [4] = { item = 505, name = "Embersteel Belts", prof = BS },
  })
  Fixture.stubItems()
  local index = ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" })
  ns.Matcher.SetIndex(index)
  -- One sword is indexed, so the word "sword" alone names it (step 4.4).
  Assert.equal(Fixture.why(assert(expect(ns, "LF ironclaw sword", "item:910"))), "lf+sword")
  Assert.equal(Fixture.why(assert(expect(ns, "LF 2 ironclaw swords", "item:910"))), "lf+swords", "not by the rod's nickname")
  expect(ns, "LF embersteel belts", "item:505", "a live name is never blocked by another's plural")
  Assert.same(filedNames(index), { "embersteel belt", "ironclaw sword", "ironclaw swords" })
end

-- A blocked name that is also a live recipe's short name is a lead for that recipe's profession
-- ("LFC philosopher's stone" with Primal Philosopher's Stone live), under that short name's rules.
local function testBlockedNameIsShortName()
  local ns = Fixture.load()
  local db = ns.Defaults.Db()
  db.characters["Smith-Realm"] = Fixture.character({ BS }, {
    [1] = { name = "Primal Philosopher's Stone", prof = BS },
    [2] = { name = "Philosopher's Stone", prof = BS, muted = true },
    [3] = { name = "Shadowfang Heavy Edge", prof = BS },
    [4] = { name = "Shadowfang", prof = BS, muted = true },
    [5] = { item = 501, name = "Rough Girdle", prof = BS },
  })
  db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, { [6] = { name = "Bolt of Silk", prof = TAILOR } })
  Fixture.stubItems()
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  local result = assert(expect(ns, "LFC philosopher's stone", "profession:" .. BS))
  Assert.equal(Fixture.why(result), "lfc+philosopher's stone")
  Assert.equal(result.entries[1].recipeKey, 1)
  -- The name beats the armor guess of a bare "LF crafter" (step 4.7).
  Fixture.stubClasses({ ["Player-1-M"] = "MAGE" })
  expect(ns, "LF crafter philosopher's stone", "profession:" .. BS, "not the mage's tailor", "Player-1-M")
  expect(ns, "LFC primal philosopher's stone", "item:primal philosopher's stone")
  -- A one-word short name still needs a second word (§6.2 item 1).
  expect(ns, "LF tank for shadowfang keep", "stop:nomatch")
  expect(ns, "LF shadowfang weapon", "stop:nomatch", "weapon is no second word without an enchant")
end

-- Only the names that hold a phrase of a live recipe are filed (index memory).
local function testOnlyNeededNamesFiled()
  local ns = Fixture.load()
  local index = blockedIndex(ns, { muted = true })
  Assert.same(filedNames(index), { "lionheart plume", "runecloth satchel", "white linen sash" })
  Assert.equal(index.nameIndex.heavy, nil, "a blocked name is no phrase record")
end

return function()
  testBlockedNames({ muted = true }, "muted")
  testBlockedNames({ bind = 0 }, "unbound")
  testPluralOfBlockedName()
  testBlockedNameIsShortName()
  testOnlyNeededNamesFiled()
  Wow.reset()
end
