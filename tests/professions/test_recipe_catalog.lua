local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")

-- Professions/RecipeCatalog (spec cannot-make §5, §6.4, §8).
local BS, ENCH = Fixture.BS, Fixture.ENCH
local STAMINA, CRUSADER, ICY, OIL = 1, 2, 3, 4
local UNLISTED = 99
local NAMES = {
  [STAMINA] = "Enchant Bracer - Minor Stamina",
  [CRUSADER] = "Enchant Weapon - Crusader",
  [ICY] = "Enchant Weapon - Icy Chill",
  [OIL] = "Minor Wizard Oil",
}
local TEXTS = {
  [STAMINA] = "Permanently enchant bracers to increase stamina by 1.",
  [CRUSADER] = "Permanently enchant a weapon to often heal and increase strength by 100 for 15 sec.",
  [ICY] = "Permanently enchant a weapon to often chill the target.",
}

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, inner in pairs(value) do
    result[key] = copy(inner)
  end
  return result
end

-- The states of Enchanting (spec §8). silent: Crusader, which nobody knows, is silenced.
local STATES = {
  { name = "off", locale = "deDE", list = true, texts = true },
  { name = "no list" },
  { name = "a list of another build", list = true, build = "9" },
  { name = "doubtful", list = true, texts = true, unsure = true },
  { name = "loading", list = true, silent = true },
  { name = "ready", list = true, texts = true, silent = true },
}

-- "Me" is an enchanter and smith who stores only Minor Stamina. Wow's build is "0".
local function setup(state)
  local ns = Fixture.load(state.flavor or "forever")
  Wow.stub("GetLocale", function()
    return state.locale or "enUS"
  end)
  Wow.stub("UnitName", function()
    return "Me"
  end)
  ns.PlayerName.Init()
  local db = ns.Defaults.Db()
  local me = Fixture.character({ ENCH, BS }, { [STAMINA] = { name = NAMES[STAMINA], prof = ENCH } })
  me.professions[ENCH].unsure = state.unsure
  db.characters.Me = me
  if state.list then
    db.catalog = { [ENCH] = { build = state.build or "0", names = copy(NAMES), texts = state.texts and copy(TEXTS) or {} } }
  end
  ns.CannotMakeLookup = Fresh.require("Model.CannotMakeLookup")
  local Catalog = Fresh.require("Professions.RecipeCatalog")
  ns.Index.Configure(db, { ownKey = "Me" })
  ns.CannotMakeLookup.Configure(db)
  Catalog.Configure(db)
  ns.Index.Rebuild()
  ns.Slicer.Drain()
  return ns, Catalog, db, me
end

local function isSilenced(ns, recipeID)
  local cannot = ns.Index.Current().cannot
  return cannot ~= nil and cannot.links[recipeID] and true or false
end

local function unsureOf(character)
  return { [ENCH] = character.professions[ENCH].unsure, [BS] = character.professions[BS].unsure }
end

local BOTH = { [ENCH] = true, [BS] = true }

-- A finished walk of the Enchanting window, as ReadJob and ModernReader leave the job.
local function walk(fields)
  local job = { key = ENCH, charKey = "Me", listed = NAMES, readKeys = { [ENCH] = true }, firstRead = {}, named = true }
  for key, value in pairs(fields or {}) do
    job[key] = value
  end
  return job
end

-- What a chat line gives once the running lookup job is done.
local function chatOutcome(ns, line)
  ns.Slicer.Drain()
  ns.Matcher.SetIndex(ns.Index.Current())
  return (Fixture.outcome(ns, line))
end

-- In game a secret ID is still a number, so only issecretvalue can stop it. Wow.secret gives a table.
local function makeSecret(ns, recipeID)
  local realSecret = ns.FlavorCompat.issecretvalue
  ns.FlavorCompat.issecretvalue = function(value)
    return value == recipeID or realSecret(value)
  end
end

---------------------------------------------------------------- the list

local function testSaveMergesTheSameBuild()
  local _, Catalog, db = setup({})
  Assert.equal(db.catalog, nil, "absent until the first save")
  Catalog.Save(ENCH, { [CRUSADER] = NAMES[CRUSADER] })
  Assert.same(db.catalog, { [ENCH] = { build = "0", names = { [CRUSADER] = NAMES[CRUSADER] }, texts = {} } })
  Assert.truthy(Catalog.SaveText(CRUSADER, TEXTS[CRUSADER]))
  local before = db.catalog[ENCH].names
  Catalog.Save(ENCH, { [ICY] = NAMES[ICY] })
  Assert.same(db.catalog[ENCH].names, { [CRUSADER] = NAMES[CRUSADER], [ICY] = NAMES[ICY] })
  Assert.same(before, { [CRUSADER] = NAMES[CRUSADER] }, "a job may still read the old table")
  Assert.same(db.catalog[ENCH].texts, { [CRUSADER] = TEXTS[CRUSADER] })
  Assert.same(Catalog.MissingTexts(), { ICY }, "a newly listed enchant has no text yet")
  Catalog.Save(BS, { [50] = "Iron Belt" })
  Assert.same(db.catalog[BS], { build = "0", names = { [50] = "Iron Belt" }, texts = {} })
  Assert.truthy(db.catalog[ENCH], "the other profession's list stays")
end

local function testSaveMergesItems()
  local _, Catalog, db = setup({})
  Catalog.Save(ENCH, { [OIL] = NAMES[OIL] }, { [OIL] = 20744 })
  Assert.same(db.catalog[ENCH].items, { [OIL] = 20744 })
  local before = db.catalog[ENCH].items
  Catalog.Save(ENCH, { [5] = "Runed Rod" }, { [5] = 6218 })
  Assert.same(db.catalog[ENCH].items, { [OIL] = 20744, [5] = 6218 })
  Assert.same(before, { [OIL] = 20744 }, "a job may still read the old table")
end

local function testNewBuildReplacesTheList()
  local _, Catalog, db = setup({ list = true, texts = true })
  Wow.stub("GetBuildInfo", function()
    return "1.60.2", "70500", "Jan 5 2027", 16001
  end)
  Assert.same(Catalog.MissingTexts(), {}, "a list of another build is ignored")
  Assert.falsy(Catalog.SaveText(CRUSADER, TEXTS[CRUSADER]))
  Catalog.Save(ENCH, { [ICY] = NAMES[ICY] })
  Assert.same(db.catalog, { [ENCH] = { build = "70500", names = { [ICY] = NAMES[ICY] }, texts = {} } })
end

-- A list without a build could never be told from one of another game version.
local function testUnknownBuildSavesNothing()
  for _, list in ipairs({ false, true }) do
    local _, Catalog, db = setup({ list = list })
    local before = copy(db.catalog)
    Wow.stub("GetBuildInfo", function()
      return nil
    end)
    Catalog.Save(ENCH, { [UNLISTED] = "Enchant Boots - New" })
    Assert.same(db.catalog, before)
  end
end

local function testTexts()
  local _, Catalog, db = setup({ list = true })
  Assert.same(Catalog.MissingTexts(), { STAMINA, CRUSADER, ICY }, "learned ones too, no oil, in ID order")
  for _, text in ipairs({ "", "Increases stamina by $s1.", "Increases stamina by 0 for 5 min." }) do
    Assert.falsy(Catalog.SaveText(CRUSADER, text), text)
  end
  Assert.falsy(Catalog.SaveText(CRUSADER, nil))
  Assert.falsy(Catalog.SaveText(OIL, TEXTS[ICY]), "no enchant")
  Assert.falsy(Catalog.SaveText(UNLISTED, TEXTS[ICY]))
  Assert.same(db.catalog[ENCH].texts, {})
  Assert.equal(Catalog.SaveText(CRUSADER, TEXTS[CRUSADER]), true)
  Assert.same(db.catalog[ENCH].texts, { [CRUSADER] = TEXTS[CRUSADER] })
  Assert.same(Catalog.MissingTexts(), { STAMINA, ICY })

  _, Catalog = setup({})
  Catalog.Save(ENCH, { [90001] = NAMES[ICY], [7418] = NAMES[STAMINA], [44] = NAMES[CRUSADER] })
  Assert.same(Catalog.MissingTexts(), { 44, 7418, 90001 })
end

local function testNoListInAnotherLanguage()
  local _, Catalog, db = setup({ locale = "deDE" })
  Catalog.Save(ENCH, NAMES)
  Assert.equal(db.catalog, nil)
  _, Catalog, db = setup({ locale = "deDE", list = true })
  local before = copy(db.catalog)
  Catalog.Save(ENCH, { [50] = "Waffe" })
  Assert.same(Catalog.MissingTexts(), {})
  Assert.falsy(Catalog.SaveText(CRUSADER, TEXTS[CRUSADER]))
  Assert.same(db.catalog, before, "the English list of this build stays for the switch back")
end

---------------------------------------------------------------- a learned recipe

local function testLearnedRecipe()
  for _, state in ipairs(STATES) do
    for _, inInstance in ipairs({ false, true }) do
      local ns, Catalog, _, me = setup(state)
      Wow.stub("IsInInstance", function()
        return inInstance
      end)
      Assert.equal(isSilenced(ns, CRUSADER), state.silent == true, state.name)
      Catalog.NoteLearned(ICY)
      Assert.same(me.learnt, { [ICY] = true }, state.name)
      Assert.equal(ns.Index.Current().cannot, nil, state.name .. ": dropped at once")
      ns.Slicer.Drain()
      Assert.equal(isSilenced(ns, CRUSADER), state.silent == true, state.name .. ": back for the others")
      Assert.equal(isSilenced(ns, ICY), false, state.name .. ": the learned one alerts")
      Assert.same(unsureOf(me), { [ENCH] = state.unsure }, state.name)
    end
  end
end

-- The second mark must not replace the first: that recipe would go silent.
local function testTwoLearnedInARow()
  local ns, Catalog, _, me = setup({ list = true, texts = true })
  Assert.equal(chatOutcome(ns, "lf enchant weapon crusader"), "stop:cannotMake")
  Catalog.NoteLearned(CRUSADER)
  Catalog.NoteLearned(ICY)
  Assert.same(me.learnt, { [CRUSADER] = true, [ICY] = true })
  Assert.equal(chatOutcome(ns, "lf enchant weapon crusader"), "profession:333")
  Assert.equal(isSilenced(ns, CRUSADER), false)
  Assert.equal(isSilenced(ns, ICY), false)
end

-- §5.2 case 1. It is saved, so a /reload keeps the doubt (tests/persistence/test_schema.lua).
local function testSecretLearn()
  for _, state in ipairs(STATES) do
    local ns, Catalog, _, me = setup(state)
    Catalog.NoteLearned(Wow.secret(ICY))
    Assert.equal(me.learnt, nil, state.name)
    Assert.same(unsureOf(me), BOTH, state.name)
    Assert.equal(ns.Index.Current().cannot, nil, state.name)
    ns.Slicer.Drain()
    Assert.equal(isSilenced(ns, CRUSADER), false, state.name .. ": doubtful")
    Catalog.CheckListed(Wow.secret(ICY))

    _, Catalog, _, me = setup(state)
    Catalog.NoteLearned(nil)
    Assert.equal(me.learnt, nil, state.name .. ": no ID")
    Assert.same(unsureOf(me), BOTH, state.name .. ": no ID")
  end
end

local function testSecretNumber()
  for _, state in ipairs(STATES) do
    local ns, Catalog, _, me = setup(state)
    makeSecret(ns, ICY)
    Catalog.NoteLearned(ICY)
    Assert.equal(me.learnt, nil, state.name)
    Assert.same(unsureOf(me), BOTH, state.name)

    ns, Catalog, _, me = setup(state)
    makeSecret(ns, UNLISTED)
    Catalog.CheckListed(UNLISTED)
    Assert.same(unsureOf(me), { [ENCH] = state.unsure }, state.name .. ": NoteLearned marks a secret ID")
  end
end

-- §5.2 case 4: neither stored nor in a current list.
local function testLearnedUnlisted()
  for _, state in ipairs(STATES) do
    local ns, Catalog, _, me = setup(state)
    Catalog.NoteLearned(UNLISTED)
    Catalog.CheckListed(UNLISTED)
    Assert.same(me.learnt, { [UNLISTED] = true }, state.name)
    Assert.same(unsureOf(me), BOTH, state.name)
    ns.Slicer.Drain()
    Assert.equal(isSilenced(ns, CRUSADER), false, state.name)

    -- The mark can also come while a lookup job runs, or after it: that result must not stay.
    ns, Catalog = setup(state)
    Catalog.CheckListed(UNLISTED)
    Assert.equal(ns.Index.Current().cannot, nil, state.name)

    _, Catalog, _, me = setup(state)
    Catalog.CheckListed(ICY)
    local isListed = state.list and state.build == nil
    Assert.same(unsureOf(me), isListed and { [ENCH] = state.unsure } or BOTH, state.name .. ": a listed one")

    _, Catalog, _, me = setup(state)
    me.recipes[UNLISTED] = { name = "Enchant Boots - New", prof = ENCH }
    Catalog.CheckListed(UNLISTED)
    Assert.same(unsureOf(me), { [ENCH] = state.unsure }, state.name .. ": a stored one")
  end
  local _, Catalog, db, me = setup({})
  db.catalog = { [BS] = { build = "0", names = { [50] = "Iron Belt" }, texts = {} } }
  Catalog.CheckListed(50)
  Assert.same(unsureOf(me), {}, "any profession's current list counts")
end

-- A learned recipe that nobody can name may be the one asked for. The lookup build decides that each
-- time, so a finished walk that clears `unsure` does not silence it.
local function testUnlistedLearnAlertsInChat()
  local ns, Catalog, _, me = setup({ list = true, texts = true })
  local line = "lf enchant weapon crusader"
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake")
  Catalog.NoteLearned(UNLISTED)
  Assert.equal(chatOutcome(ns, line), "profession:333", "the mark alone")
  Catalog.CheckListed(UNLISTED)
  Catalog.Settle(walk())
  ns.CannotMakeLookup.Request()
  Assert.same(unsureOf(me), { [BS] = true })
  Assert.equal(chatOutcome(ns, line), "profession:333", "the walk did not find it")

  me.recipes[UNLISTED] = { name = "Enchant Boots - New", prof = ENCH }
  Catalog.Settle(walk())
  ns.CannotMakeLookup.Request()
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake", "stored")
end

-- Listed when it was learned, so nothing became unsure; another character then saves the list of a
-- new game build, which lacks it.
local function testLearnedDropsOffTheList()
  local ns, Catalog, _, me = setup({ list = true, texts = true })
  local line = "lf enchant weapon crusader"
  Catalog.NoteLearned(ICY)
  Catalog.CheckListed(ICY)
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake")
  Wow.stub("GetBuildInfo", function()
    return "1.60.2", "70500", "Jan 5 2027", 16001
  end)
  Catalog.Save(ENCH, { [STAMINA] = NAMES[STAMINA], [CRUSADER] = NAMES[CRUSADER] })
  ns.CannotMakeLookup.Request()
  Assert.same(unsureOf(me), {})
  Assert.equal(chatOutcome(ns, line), "profession:333")
end

local function testNamelessLearnt()
  local _, Catalog, db, me = setup({ list = true })
  Assert.same(Catalog.NamelessLearnt(), {}, "nothing learned")
  db.characters.Alt = Fixture.character({ ENCH }, {})
  db.characters.Alt.learnt = { [UNLISTED] = true }
  me.learnt = { [90001] = true, [7418] = true, [44] = true, [STAMINA] = true, [ICY] = true }
  Assert.same(Catalog.NamelessLearnt(), { 44, 7418, 90001 }, "neither stored nor listed, in ID order")
  db.catalog[ENCH].build = "9"
  Assert.same(Catalog.NamelessLearnt(), { ICY, 44, 7418, 90001 }, "a list of another build names nothing")
end

-- Craft Alert stores no recipe of these, so learning one leaves no doubt.
local function testForgetOther()
  local line = "lf enchant weapon crusader"
  for _, professionKey in ipairs({ 185, 129, 356, 186, 40 }) do
    local ns, Catalog, _, me = setup({ list = true, texts = true })
    Assert.equal(Catalog.ForgetOther(UNLISTED, professionKey), true, "nothing to drop")
    Assert.falsy(ns.Slicer.IsRunning("lookup"), "nothing to drop")
    Catalog.NoteLearned(UNLISTED)
    Catalog.NoteLearned(44)
    Assert.equal(chatOutcome(ns, line), "profession:333")
    Assert.equal(Catalog.ForgetOther(UNLISTED, professionKey), true)
    Assert.same(me.learnt, { [44] = true })
    Assert.equal(chatOutcome(ns, line), "profession:333", "the other one is still in doubt")
    Assert.equal(Catalog.ForgetOther(44, professionKey), true)
    Assert.equal(me.learnt, nil, "no empty map is left")
    Assert.equal(chatOutcome(ns, line), "stop:cannotMake", professionKey)
  end

  local ns, Catalog, _, me = setup({ list = true, texts = true })
  Catalog.NoteLearned(UNLISTED)
  for _, professionKey in ipairs({ ENCH, BS, 0 }) do
    Assert.equal(Catalog.ForgetOther(UNLISTED, professionKey), false, professionKey)
  end
  Assert.equal(Catalog.ForgetOther(UNLISTED, nil), false, "the game names no profession")
  -- A profession just learned may not be stored yet when its first recipe comes.
  local enchanting = me.professions[ENCH]
  me.professions[ENCH] = nil
  Assert.equal(Catalog.ForgetOther(UNLISTED, ENCH), false, "a profession not stored yet")
  me.professions[ENCH] = enchanting
  makeSecret(ns, UNLISTED)
  Assert.equal(Catalog.ForgetOther(UNLISTED, 185), false, "a secret ID")
  Assert.same(me.learnt, { [UNLISTED] = true })
  Assert.equal(chatOutcome(ns, line), "profession:333")
end

local function testClearStored()
  local _, Catalog, db, me = setup({})
  db.characters.Alt = Fixture.character({ ENCH }, {})
  db.characters.Alt.learnt = { [STAMINA] = true }
  Catalog.ClearStored()
  me.learnt = { [STAMINA] = true, [ICY] = true }
  Catalog.ClearStored()
  Assert.same(me.learnt, { [ICY] = true }, "only what recipes holds")
  me.recipes[ICY] = { name = NAMES[ICY], prof = ENCH, muted = true }
  Catalog.ClearStored()
  Assert.equal(me.learnt, nil, "a muted one is stored; no empty map is left")
  Assert.same(db.characters.Alt.learnt, { [STAMINA] = true }, "another character's recipes do not count")
end

---------------------------------------------------------------- a finished walk

local function testSettle()
  -- { what, job fields, the mark Enchanting ends with when it was unsure before, and when it was not
  -- (sets), enabled }. Marks do not ask whether the character is on.
  local cases = {
    { "a full walk", {}, nil, enabled = false },
    { "a recipe was learned during it", { learnedDuring = true }, true },
    { "an incomplete walk", { incomplete = true }, true, sets = true },
    { "no learned recipe found", { readKeys = {} }, true },
    { "only another profession's leftovers found", { readKeys = { [BS] = true } }, true },
    { "no lookup named the window", { named = false }, true },
  }
  for _, state in ipairs(STATES) do
    for _, case in ipairs(cases) do
      local label = state.name .. ", " .. case[1]
      local _, Catalog, _, me = setup(state)
      me.enabled = case.enabled ~= false
      me.professions[ENCH].unsure, me.professions[BS].unsure = true, true
      me.learnt = { [STAMINA] = true, [ICY] = true }
      Catalog.Settle(walk(case[2]))
      Assert.same(unsureOf(me), { [ENCH] = case[3], [BS] = true }, label)
      Assert.same(me.learnt, { [ICY] = true }, label)

      _, Catalog, _, me = setup(state)
      me.professions[ENCH].unsure = nil
      Catalog.Settle(walk(case[2]))
      Assert.same(unsureOf(me), { [ENCH] = case.sets }, label .. ": was not unsure before")
    end
  end
end

-- §5.2 case 3: `read` was set for the first time without a walk of that window.
local function testFirstReadWithoutItsWindow()
  local both = { [ENCH] = true, [BS] = true }
  -- { what, job fields, the marks after it }
  local cases = {
    { "a leftover of the smith window", { readKeys = both, firstRead = { [BS] = true } }, { [BS] = true } },
    { "a leftover of a window read before", { readKeys = both }, {} },
    { "both first, both found", { readKeys = both, firstRead = both }, { [BS] = true } },
    { "the own window, not named", { firstRead = { [ENCH] = true }, named = false }, { [ENCH] = true } },
    { "the own window, named", { firstRead = { [ENCH] = true } }, {} },
    { "the own window, learned during it", { firstRead = { [ENCH] = true }, learnedDuring = true }, { [ENCH] = true } },
    { "the own window, incomplete", { firstRead = { [ENCH] = true }, incomplete = true }, { [ENCH] = true } },
  }
  -- With a list too: a profession with `read` not true is doubtful, and must stay so.
  for _, state in ipairs({ { name = "no list" }, { name = "off", locale = "deDE" }, { name = "a list", list = true } }) do
    for _, case in ipairs(cases) do
      local _, Catalog, _, me = setup(state)
      Catalog.Settle(walk(case[2]))
      Assert.same(unsureOf(me), case[3], state.name .. ", " .. case[1])
    end
  end
end

-- The window was read before, and now the walk skips a learned recipe whose name had not loaded. It has
-- no `learnt` mark when it was learned while the addon was off, so only the walk knows of it.
local function testIncompleteWalkAlertsInChat()
  local ns, Catalog, _, me = setup({ list = true, texts = true })
  local line = "lf enchant weapon crusader"
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake")
  Catalog.Settle(walk({ incomplete = true }))
  ns.CannotMakeLookup.Request()
  Assert.equal(chatOutcome(ns, line), "profession:333")
  Assert.same(unsureOf(me), { [ENCH] = true }, "only the profession of the window")

  Catalog.Settle(walk())
  ns.CannotMakeLookup.Request()
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake", "the next complete walk ends the doubt")
end

-- §5.2: an empty stored name, as an older version could store it, names nothing: the recipe may be the
-- one asked for. A walk that finds the name ends the doubt.
local function testStoredWithoutName()
  local line = "lf enchant weapon crusader"
  for _, isLearnt in ipairs({ false, true }) do
    local ns, Catalog, db, me = setup({ list = true, texts = true })
    Assert.equal(chatOutcome(ns, line), "stop:cannotMake")
    me.recipes[UNLISTED] = { name = "", prof = ENCH }
    me.learnt = isLearnt and { [UNLISTED] = true } or nil
    Catalog.Settle(walk())
    ns.CannotMakeLookup.Request()
    Assert.same(me.learnt, isLearnt and { [UNLISTED] = true } or nil, "the mark stays")
    Assert.same(Catalog.NamelessLearnt(), isLearnt and { UNLISTED } or {})
    Assert.equal(chatOutcome(ns, line), "profession:333")

    me.recipes[UNLISTED].name = "Enchant Boots - New"
    Catalog.Settle(walk())
    ns.CannotMakeLookup.Request()
    Assert.equal(me.learnt, nil)
    Assert.equal(chatOutcome(ns, line), "stop:cannotMake")

    me.recipes[UNLISTED].name = ""
    Catalog.CheckListed(UNLISTED)
    Assert.same(unsureOf(me), BOTH)
    db.catalog[ENCH].names[UNLISTED] = "Enchant Boots - New"
    me.professions[ENCH].unsure, me.professions[BS].unsure = nil, nil
    Catalog.CheckListed(UNLISTED)
    Assert.same(unsureOf(me), {}, "a current list names it")
  end
end

-- §5.2: stored under the open window's profession though the game named none.
local function testGuessedProfession()
  local ns, Catalog, _, me = setup({ list = true, texts = true })
  local line = "lf enchant weapon crusader"
  me.recipes[UNLISTED] = { name = "Enchant Weapon - New", prof = BS }
  Catalog.CheckListed(UNLISTED, false)
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake")
  me.recipes[ICY] = { name = NAMES[ICY], prof = BS }
  Catalog.CheckListed(ICY, true)
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake", "a list names its profession")
  Catalog.CheckListed(UNLISTED, true)
  Assert.same(unsureOf(me), BOTH)
  Assert.equal(chatOutcome(ns, line), "profession:333")
  Catalog.Settle(walk())
  ns.CannotMakeLookup.Request()
  Assert.equal(chatOutcome(ns, line), "stop:cannotMake", "the Enchanting walk ends its doubt")
end

-- What ModernReader does at the end of a walk (Task 3.1), from "no list" and from "doubtful".
local function testWalkEndsTheDoubt()
  for _, state in ipairs({ { name = "no list" }, { name = "doubtful", list = true, unsure = true } }) do
    for _, alt in ipairs({ "none", "disabled", "enabled" }) do
      local ns, Catalog, db = setup(state)
      if alt ~= "none" then
        db.characters.Alt = Fixture.character({ ENCH }, {})
        db.characters.Alt.enabled = alt == "enabled"
        db.characters.Alt.professions[ENCH].unsure = true
      end
      Assert.equal(isSilenced(ns, CRUSADER), false, state.name)
      Catalog.Save(ENCH, NAMES)
      Catalog.Settle(walk())
      ns.CannotMakeLookup.Request()
      ns.Slicer.Drain()
      Assert.equal(isSilenced(ns, CRUSADER), alt ~= "enabled", state.name .. ", doubtful alt: " .. alt)
      Assert.equal(isSilenced(ns, STAMINA), false, "a known one never")
    end
  end
end

---------------------------------------------------------------- where nothing is kept

local function callAll(Catalog)
  Catalog.Save(ENCH, NAMES)
  Catalog.SaveText(CRUSADER, TEXTS[CRUSADER])
  Catalog.NoteLearned(ICY)
  Catalog.NoteLearned(Wow.secret(ICY))
  Catalog.CheckListed(UNLISTED)
  Catalog.Settle(walk({ firstRead = { [ENCH] = true, [BS] = true }, named = false }))
  Catalog.ClearStored()
  Assert.equal(Catalog.ForgetOther(UNLISTED, 185), false)
  Assert.same(Catalog.NamelessLearnt(), {})
end

local function testOtherFlavorsUntouched()
  for _, flavor in ipairs({ "retail", "era", "tbc", "wrath", "cata", "mop" }) do
    local ns, Catalog, db, me = setup({ flavor = flavor })
    me.learnt = { [UNLISTED] = true }
    local before = copy(db)
    callAll(Catalog)
    Assert.same(Catalog.MissingTexts(), {}, flavor)
    Assert.same(db, before, flavor)
    Assert.falsy(ns.Slicer.IsRunning("lookup"), flavor)
  end
end

-- A character with no crafting profession has no record: nothing to mark, nothing raises.
local function testNoRecord()
  local _, Catalog, db = setup({})
  db.characters = {}
  Catalog.NoteLearned(ICY)
  Catalog.NoteLearned(Wow.secret(ICY))
  Catalog.CheckListed(UNLISTED)
  Catalog.ClearStored()
  Assert.same(Catalog.NamelessLearnt(), {})
  Assert.equal(Catalog.ForgetOther(UNLISTED, 185), true, "the answer is about the profession alone")
  Assert.same(db.characters, {})
end

-- The readers call in on every flavor, and before the saved data loaded.
local function testNotConfigured()
  for _, flavor in ipairs({ "forever", "retail" }) do
    setup({ flavor = flavor })
    local Catalog = Fresh.require("Professions.RecipeCatalog")
    callAll(Catalog)
    Assert.same(Catalog.MissingTexts(), {}, flavor)
  end
end

return function()
  testSaveMergesTheSameBuild()
  testSaveMergesItems()
  testNewBuildReplacesTheList()
  testUnknownBuildSavesNothing()
  testTexts()
  testNoListInAnotherLanguage()
  testLearnedRecipe()
  testTwoLearnedInARow()
  testSecretLearn()
  testSecretNumber()
  testLearnedUnlisted()
  testUnlistedLearnAlertsInChat()
  testLearnedDropsOffTheList()
  testNamelessLearnt()
  testForgetOther()
  testClearStored()
  testSettle()
  testFirstReadWithoutItsWindow()
  testIncompleteWalkAlertsInChat()
  testStoredWithoutName()
  testGuessedProfession()
  testWalkEndsTheDoubt()
  testOtherFlavorsUntouched()
  testNoRecord()
  testNotConfigured()
  Wow.reset()
end
