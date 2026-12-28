local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")
local Walk = require("tests.helpers.walk_fixture")

-- What a walk of the profession window does to the saved list, the doubt marks and the lookup (spec
-- cannot-make §5.2, §6.1, §8). A walk that misses something: test_incomplete_walk.lua.
local BS, ENCH, COOKING = Walk.BS, Walk.ENCH, Walk.COOKING
local OWN_ENCH, OWN_BS, UNLOADED = Walk.OWN_ENCH, Walk.OWN_BS, Walk.UNLOADED
local REQUEST, BRACER, CRUSADER, STATS = Walk.REQUEST, Walk.BRACER, Walk.CRUSADER, Walk.STATS
local setup, open, close, walk, tick = Walk.setup, Walk.open, Walk.close, Walk.walk, Walk.tick
local enchant, prof, me, clear, slowReads = Walk.enchant, Walk.prof, Walk.me, Walk.clear, Walk.slowReads
local frame, delays = Wow.runFrames, Wow.delays

local TEXTS = {
  [1] = "Permanently enchant bracers to increase the health of the wearer by 5.",
  [2] = "Permanently enchant a melee weapon to often increase Strength by 100 for 15 sec.",
}

local function names(db)
  return db.catalog and db.catalog[ENCH] and db.catalog[ENCH].names
end

local function fire(delay)
  Assert.equal(Wow.pendingTimers(delay), 1, "timers of " .. delay .. " s")
  Wow.runTimer(delay)
end

-- → the IDs of the recipes whose profession the game is asked for from now on.
local function countLookups()
  local api, lookups = _G["C_TradeSkillUI"], {}
  ---@type fun(id: number): table|nil
  local original = api.GetProfessionInfoByRecipeID
  rawset(api, "GetProfessionInfoByRecipeID", function(id)
    lookups[#lookups + 1] = id
    return original(id)
  end)
  return lookups
end

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then
      return true
    end
  end
  return false
end

---------------------------------------------------------------- the list and the lookup

-- No recipe changed, and still the lookup is built: else the first open after the update would save a
-- list and silence nothing.
local function testFirstOpen()
  local ns, state, db, calls = setup()
  state.recipes[3] = enchant(3, CRUSADER, true)
  state.recipes[3].isRecraft = true
  state.recipes[4] = enchant(4, "Belt 4", false, OWN_BS) -- a leftover of the window before
  Fixture.expect(ns, REQUEST, "profession:333")
  walk(ns)
  Assert.same(calls, { "save", "settle", "texts", "lookup" })
  Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER })
  Assert.equal(db.catalog[BS], nil)
  Assert.equal(me(db).recipes[2], nil, "an unlearned recipe is listed, not stored")
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
  Fixture.expect(ns, "LF enchanter health bracer", "item:enchant bracer - health")
end

-- A link carries the sender's language and the list only English names, so the item an unlearned recipe
-- makes is saved too.
local function testForeignItemLink()
  local ns, state, db = setup()
  state.recipes[3] = enchant(3, "Torch of Light", false)
  state.recipes[3].item = 777
  local line = "LF enchanter to craft |cff0070dd|Hitem:777::::|h[Antorcha de luz]|h|r"
  Fixture.expect(ns, line, "profession:333")
  walk(ns)
  Assert.same(db.catalog[ENCH].items, { [3] = 777 })
  Fixture.expect(ns, line, "stop:cannotMake")
  Fixture.expect(ns, "LF enchanter to craft |Hitem:778|h[Antorcha de luz]|h", "profession:333", "an item no list has")
end

-- A leftover of the window before whose data has not loaded names no profession, so it is not listed as
-- the window's own. On the wrong list it would hide, once learned, that it answers a weaker request.
local function testUnloadedLeftoverIsNotListed()
  local ns, state, db = setup()
  local greater = enchant(3, "Enchant Bracer - Greater Health", false, UNLOADED)
  local enchants = state.recipes
  state.base = BS
  state.recipes = { { id = 20, name = "Belt 20", learned = true, profession = OWN_BS }, greater }
  walk(ns)
  close()
  Assert.same(db.catalog[BS].names, { [20] = "Belt 20" })

  state.base = ENCH
  greater.learned, greater.profession = true, OWN_ENCH
  enchants[1].learned = false
  enchants[3] = greater
  state.recipes = enchants
  me(db).recipes[1] = nil
  walk(ns)
  Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER, [3] = "Enchant Bracer - Greater Health" })
  Fixture.expect(ns, "LF enchanter bracer health", "item:enchant bracer - greater health")
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

-- The same leftover, known and stored by its own window. A lookup that names no profession must not move
-- it to the window's; whether the own window could name it or not, the enchant still answers.
local function testUnloadedLeftoverStaysWhereItIsStored()
  for _, profession in ipairs({ OWN_ENCH, UNLOADED }) do
    local ns, state, db = setup()
    local greater = enchant(3, "Enchant Bracer - Greater Health", true, profession)
    state.recipes = { enchant(1, BRACER, false), greater, enchant(4, STATS, true) }
    me(db).recipes[1] = nil
    walk(ns)
    close()
    greater.profession = UNLOADED
    state.base = BS
    state.recipes = { { id = 20, name = "Belt 20", learned = true, profession = OWN_BS }, greater }
    walk(ns)
    local stored = me(db).recipes[3]
    Assert.same({ stored.prof, stored.muted == nil }, { ENCH, true })
    Assert.equal(prof(db, BS).unsure, true, "it may be of this window")
    Fixture.expect(ns, "LF enchanter bracer health", "item:enchant bracer - greater health")

    close()
    table.remove(state.recipes)
    walk(ns)
    Assert.equal(prof(db, BS).unsure, nil, "the next open walks again")
  end
end

-- An enchant first seen as such a leftover. Its own window names it, so there it moves without a doubt.
local function testUnloadedLeftoverMovesToItsWindow()
  local ns, state, db = setup()
  local greater = enchant(3, "Enchant Bracer - Greater Health", true, UNLOADED)
  local enchants = { state.recipes[1], state.recipes[2], greater }
  state.base = BS
  state.recipes = { { id = 20, name = "Belt 20", learned = true, profession = OWN_BS }, greater }
  walk(ns)
  Assert.equal(me(db).recipes[3].prof, BS)
  close()
  greater.profession = OWN_ENCH
  state.base = ENCH
  state.recipes = enchants
  walk(ns)
  Assert.equal(me(db).recipes[3].prof, ENCH)
  Assert.equal(prof(db, ENCH).unsure, nil)
  Fixture.expect(ns, "LF enchanter greater health bracer", "item:enchant bracer - greater health")
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

-- Only Forever has the doubt that makes up for it: Retail stores it under the window, as before.
local function testUnloadedLeftoverOnRetail()
  local ns, state, db = setup({ flavor = "retail" })
  state.base = BS
  state.recipes = { enchant(1, BRACER, true, UNLOADED) }
  walk(ns)
  Assert.equal(me(db).recipes[1].prof, BS)
  Assert.equal(prof(db, BS).unsure, nil)
end

-- No walk. Missing texts are fetched again and the lookup stays, also when another character is in doubt.
-- A doubt about this one walks again instead: test_incomplete_walk.lua, testDoubtAfterTheRead.
local function testAlreadyRead()
  -- { what, client language, texts the game has, another character in doubt, texts to fetch, outcome }
  local cases = {
    { "off", "deDE", {}, false, false, "profession:333" },
    { "another character in doubt", nil, {}, true, true, "profession:333" },
    { "loading", nil, {}, false, true, "stop:cannotMake" },
    { "ready", nil, TEXTS, false, false, "stop:cannotMake" },
  }
  for _, case in ipairs(cases) do
    local what, locale, texts, isAltInDoubt, isMissing, outcome = unpack(case, 1, 6)
    local ns, state, db, calls = setup({ locale = locale })
    state.texts = texts
    if isAltInDoubt then
      db.characters.Alt = Fixture.character({ ENCH }, {})
      db.characters.Alt.professions[ENCH].unsure = true
    end
    walk(ns)
    for _, delay in ipairs(isMissing and { 1, 5, 30 } or {}) do
      frame()
      fire(delay)
    end
    frame()
    Assert.same(delays(), {}, what)
    close()
    clear(calls)
    open()
    Assert.equal(ns.Slicer.IsRunning("read"), false, what)
    Assert.equal(ns.Slicer.IsRunning("texts"), isMissing, what)
    Assert.same(calls, { "texts" }, what)
    Fixture.expect(ns, REQUEST, outcome, what)
  end
end

-- Closing the window does not stop the texts, and neither a walk nor the shortcut of another window
-- touches their timer.
local function testOtherWindowLeavesTheTexts()
  local ns, state, db = setup()
  walk(ns)
  frame()
  fire(1)
  frame()
  Assert.same(delays(), { 5 })
  close()
  Assert.same(delays(), { 5 })
  state.base = BS
  state.recipes = { { id = 20, name = "Belt 20", learned = true, profession = OWN_BS } }
  walk(ns)
  Assert.same(delays(), { 5 }, "the Blacksmithing walk did not queue texts")
  Assert.same(db.catalog[BS].names, { [20] = "Belt 20" })
  close()
  open()
  Assert.equal(ns.Slicer.IsRunning("read"), false, "already read")
  Assert.same(delays(), { 5 }, "nor did its shortcut")
end

-- The rebuild is asked for, and its end builds the lookup.
local function testChangedRecipe()
  local ns, state, _, calls = setup()
  state.recipes[3] = enchant(3, STATS, true)
  walk(ns)
  Assert.same({ calls[1], calls[2], calls[3], calls[4] }, { "save", "settle", "texts", "rebuild:read" })
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

-- A list of this build saved by an earlier session, and its lookup. Its recipe 5 is not in the window.
local function withSavedList(texts, locale)
  local ns, state, db, calls = setup({ locale = locale })
  local saved = { [1] = BRACER, [2] = CRUSADER, [5] = "Enchant Boots - Speed" }
  db.catalog = { [ENCH] = { build = "0", names = saved, texts = ns.TableKit.CopyMap(texts) } }
  ns.Index.Rebuild()
  ns.Slicer.Drain()
  clear(calls)
  return ns, state, db, calls
end

-- How a walk of the window can end. ends: whether it ends a doubt; change: what is different about the
-- one learned recipe; run: how it is walked, unless at once.
local WALKS = {
  { what = "a full walk", ends = true },
  {
    what = "one learned during it",
    run = function(ns)
      slowReads()
      open()
      tick()
      ns.ModernReader.ForgetReads()
      ns.Slicer.Drain()
    end,
  },
  {
    what = "no learned recipe found",
    change = function(recipe)
      recipe.learned = false
    end,
  },
  {
    what = "not named",
    change = function(recipe)
      recipe.profession = UNLOADED
    end,
  },
}

local function walkTo(ending, ns, state)
  if ending.change then
    ending.change(state.recipes[1])
  end
  local run = ending.run or walk
  run(ns)
end

-- The first walk of a session over a saved list: the names are merged and the texts stay, however the
-- walk ended. Only the doubt depends on that.
local function testWalkOverASavedList()
  local speed = "Permanently enchant boots to increase movement speed slightly."
  local ready = { [1] = TEXTS[1], [2] = TEXTS[2], [5] = speed }
  -- { what, the saved texts, unsure before the walk, the texts missing after it }
  local states = {
    { "doubtful", ready, true, { 3 } },
    { "loading", { [5] = speed }, nil, { 1, 2, 3 } },
    { "ready", ready, nil, { 3 } },
  }
  for _, case in ipairs(states) do
    for _, ending in ipairs(WALKS) do
      local label = case[1] .. ", " .. ending.what
      local texts, unsure, missing = unpack(case, 2, 4)
      local ns, state, db, calls = withSavedList(texts)
      prof(db, ENCH).unsure = unsure
      me(db).learnt = { [1] = true }
      state.recipes[3] = enchant(3, STATS, false)
      walkTo(ending, ns, state)
      local after = not ending.ends and unsure or nil
      Assert.same(calls, { "save", "settle", "texts", "lookup" }, label)
      Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER, [3] = STATS, [5] = "Enchant Boots - Speed" }, label)
      Assert.same(ns.RecipeCatalog.MissingTexts(), missing, label)
      Assert.equal(prof(db, ENCH).unsure, after, label)
      Assert.equal(me(db).learnt, nil, label)
      Fixture.expect(ns, REQUEST, after and "profession:333" or "stop:cannotMake", label)
    end
  end
end

local function testEmptyListIsNotSaved()
  local ns, state, db, calls = setup()
  state.recipes = {}
  walk(ns)
  Assert.equal(db.catalog, nil)
  Assert.same(calls, { "settle", "texts", "lookup" })
end

---------------------------------------------------------------- nothing stale silences

-- Learned while the addon was off. The rebuild waits out combat, so the lookup of before the walk must
-- not answer until then.
local function testNewRecipeAlertsAtOnce()
  local ns, state = setup()
  walk(ns)
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
  ns.ModernReader.ForgetReads()
  state.recipes[2].learned = true
  local outcome
  state.onFinished = function()
    outcome = Fixture.outcome(ns, REQUEST)
  end
  walk(ns)
  Assert.equal(outcome, "profession:333", "before the rebuild")
  Fixture.expect(ns, REQUEST, "item:enchant weapon - crusader")
end

-- The same for what a cut-off walk stored.
local function testNewRecipeOfACutOffWalk()
  local ns, state = setup()
  walk(ns)
  ns.ModernReader.ForgetReads()
  slowReads()
  state.recipes = { enchant(2, CRUSADER, true), enchant(1, BRACER, true) }
  open()
  tick()
  ns.Slicer.Cancel("read")
  Fixture.expect(ns, REQUEST, "profession:333", "before the rebuild")
  ns.Slicer.Drain()
  Fixture.expect(ns, REQUEST, "item:enchant weapon - crusader")
end

---------------------------------------------------------------- a cut-off walk

-- Review Focus 4: the old list and the old lookup still answer.
local function testClosedAtOnce()
  local ns, state, db = setup()
  walk(ns)
  close()
  ns.ModernReader.ForgetReads() -- as after a learned recipe, so that the open walks
  slowReads()
  open()
  tick()
  close()
  tick()
  Fixture.expect(ns, REQUEST, "stop:cannotMake", "nothing changed")
  frame()

  state.recipes[1].name = "Enchant Bracer - Renamed"
  ns.ModernReader.ForgetReads()
  state.recipes[3] = enchant(3, STATS, false) -- another count, so a new walk
  open()
  tick()
  close()
  frame()
  Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER }, "a cut-off walk saves nothing")
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

-- The walk has noted a new recipe when the window closes: the list, the marks and the lookup stay.
local function testClosedOverASavedList()
  -- { what, client language, unsure before the walk, outcome before and after }
  local cases = {
    { "off", "deDE", nil, "profession:333" },
    { "doubtful", nil, true, "profession:333" },
    { "ready", nil, nil, "stop:cannotMake" },
  }
  for _, case in ipairs(cases) do
    local what, locale, unsure, outcome = unpack(case, 1, 4)
    local ns, state, db, calls = withSavedList(TEXTS, locale)
    prof(db, ENCH).unsure = unsure
    me(db).learnt = { [1] = true }
    ns.Index.Rebuild()
    ns.Slicer.Drain()
    table.insert(state.recipes, 1, enchant(3, STATS, false))
    slowReads()
    open()
    tick()
    close()
    frame()
    Assert.equal(ns.Slicer.IsRunning("read"), false, what)
    Assert.same(calls, {}, what)
    Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER, [5] = "Enchant Boots - Speed" }, what)
    Assert.same({ prof(db, ENCH).unsure, me(db).learnt }, { unsure, { [1] = true } }, what)
    Fixture.expect(ns, REQUEST, outcome, what)
  end
end

local function testResumed()
  local ns, _, db, calls = setup()
  slowReads()
  open()
  tick()
  close()
  frame()
  Assert.equal(db.catalog, nil)
  Assert.same(calls, {})
  walk(ns)
  Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER }, "the notes of both halves")
end

local function testAnotherCountStartsWithoutTheNotes()
  local ns, state, db = setup()
  slowReads()
  state.recipes[3] = enchant(3, STATS, false)
  open()
  tick() -- notes recipe 1
  close()
  frame()
  table.remove(state.recipes, 1)
  walk(ns)
  Assert.same(names(db), { [2] = CRUSADER, [3] = STATS })
end

---------------------------------------------------------------- the marks

-- Only those of the window's own profession and of stored recipes.
local function testCleanWalkClearsTheMarks()
  local ns, state, db = setup()
  state.recipes[3] = enchant(3, STATS, false)
  prof(db, ENCH).unsure, prof(db, BS).unsure = true, true
  me(db).learnt = { [1] = true, [3] = true }
  walk(ns)
  Assert.equal(prof(db, ENCH).unsure, nil)
  Assert.equal(prof(db, BS).unsure, true)
  Assert.same(me(db).learnt, { [3] = true })
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

-- The doubt stays, and the next open walks again and ends it.
local function testLearnedDuringTheWalk()
  local ns, _, db, calls = setup()
  prof(db, ENCH).unsure = true
  slowReads()
  open()
  tick()
  ns.ModernReader.ForgetReads()
  ns.Slicer.Drain()
  Assert.same(calls, { "save", "settle", "texts", "lookup" })
  Assert.equal(prof(db, ENCH).unsure, true)
  Assert.truthy(names(db)[2], "the list is saved all the same")
  Fixture.expect(ns, REQUEST, "profession:333")
  close()
  open()
  Assert.equal(ns.Slicer.IsRunning("read"), true)
  ns.Slicer.Drain()
  Assert.equal(prof(db, ENCH).unsure, nil)
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

local function testNoLearnedRecipe()
  local ns, state, db, calls = setup()
  prof(db, ENCH).unsure = true
  state.recipes = { enchant(2, CRUSADER, false) }
  walk(ns)
  Assert.same(calls, { "save", "settle", "texts", "lookup" })
  Assert.same(names(db), { [2] = CRUSADER })
  Assert.equal(prof(db, ENCH).unsure, true)
  close()
  open()
  Assert.equal(ns.Slicer.IsRunning("read"), true)
end

-- §5.2 case 3: a learned leftover marks its own profession as read, though its window was not walked.
local function testLeftoverMakesItsProfessionUnsure()
  local ns, state, db = setup()
  Assert.equal(prof(db, BS).read, false)
  state.recipes[3] = { id = 20, name = "Belt 20", learned = true, profession = OWN_BS }
  walk(ns)
  Assert.same({ prof(db, BS).read, prof(db, BS).unsure }, { true, true })
  Assert.equal(prof(db, ENCH).unsure, nil)
  Assert.equal(names(db)[20], nil)
end

-- The same for the window's own profession when no learned recipe named it. The unlearned recipe 2
-- does name it, and that must not count.
local function testUnnamedWalk()
  for _, row in ipairs({ { unread = true, unsure = true }, { unread = false, unsure = nil } }) do
    local ns, state, db, calls = setup({ unread = row.unread })
    state.recipes[1].profession = UNLOADED
    walk(ns)
    Assert.same(calls, { "save", "settle", "texts", "lookup" })
    Assert.equal(prof(db, ENCH).read, true)
    Assert.equal(prof(db, ENCH).unsure, row.unsure)
    Assert.truthy(names(db)[2])
  end
end

-- §5.2: a learned recipe whose name has not loaded. It may be the one asked for, so the doubt is there
-- at once, also when a walk before it had ended the doubt, and the next open walks again.
local function testNamelessRecipe()
  for _, noName in ipairs({ false, "" }) do
    local ns, state, db = setup()
    walk(ns)
    Fixture.expect(ns, REQUEST, "stop:cannotMake")
    close()
    ns.ModernReader.ForgetReads()
    state.recipes[3] = enchant(3, noName or nil, true)
    local outcome
    state.onFinished = function()
      outcome = Fixture.outcome(ns, REQUEST)
    end
    walk(ns)
    Assert.equal(outcome, "profession:333", "before the new lookup")
    Assert.equal(prof(db, ENCH).unsure, true)
    Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER })
    Fixture.expect(ns, REQUEST, "profession:333")
    close()
    state.recipes[3].name = STATS
    open()
    Assert.equal(ns.Slicer.IsRunning("read"), true, "not settled")
    ns.Slicer.Drain()
    Assert.equal(prof(db, ENCH).unsure, nil)
    Fixture.expect(ns, REQUEST, "stop:cannotMake")
  end
end

-- A name stored before stays, so the recipe still alerts under it.
local function testNoNameKeepsTheStoredOne()
  local ns, state, db = setup()
  state.recipes[1].name = ""
  walk(ns)
  Assert.equal(me(db).recipes[1].name, BRACER)
  Assert.equal(prof(db, ENCH).unsure, true)
  Fixture.expect(ns, "LF enchanter health bracer", "item:enchant bracer - health")
end

-- An unlearned one is only missing from the list, and a kind the walk always skips says nothing.
local function testNamelessWithoutDoubt()
  local ns, state, db = setup()
  state.recipes[3] = enchant(3, nil, false)
  state.recipes[4] = enchant(4, "", false)
  state.recipes[5] = enchant(5, nil, true)
  state.recipes[5].isDummyRecipe = true
  walk(ns)
  Assert.equal(prof(db, ENCH).unsure, nil)
  Assert.same(names(db), { [1] = BRACER, [2] = CRUSADER })
  Fixture.expect(ns, REQUEST, "stop:cannotMake")
end

-- A `learnt` ID without a name puts all professions in doubt, until the game says that it belongs to a
-- profession Craft Alert stores nothing of. It was learned in an instance, where nobody asked.
local function testForgetsOtherProfessions()
  for _, info in ipairs({ { professionID = COOKING }, { professionID = 2873, parentProfessionID = COOKING } }) do
    local ns, state, db = setup()
    me(db).learnt = { [98] = true, [99] = true }
    state.lookups = { [98] = info }
    walk(ns)
    Assert.same(me(db).learnt, { [99] = true }, "the game does not know 99")
    Fixture.expect(ns, REQUEST, "profession:333")
    close()
    ns.ModernReader.ForgetReads()
    state.lookups[99] = info
    walk(ns)
    Assert.equal(me(db).learnt, nil)
    Fixture.expect(ns, REQUEST, "stop:cannotMake")
  end
end

---------------------------------------------------------------- where the check is off

-- No list, no text, no lookup and no extra API call; the marks are still settled.
local function testAnotherLanguage()
  local ns, state, db = setup({ locale = "deDE" })
  prof(db, ENCH).unsure = true
  me(db).learnt = { [1] = true }
  local lookups = countLookups()
  walk(ns)
  Assert.equal(db.catalog, nil)
  Assert.same(state.textRequests, {})
  Assert.equal(ns.Index.Current().cannot, nil)
  Assert.equal(contains(lookups, 2), false, "the unlearned recipe is dropped before its lookup")
  Assert.same({ prof(db, ENCH).unsure == nil, me(db).learnt == nil }, { true, true })
  Fixture.expect(ns, REQUEST, "profession:333")

  -- The English list of this build may still be there, and the client can be switched back.
  close()
  ns.ModernReader.ForgetReads()
  state.recipes[3] = enchant(3, nil, true)
  walk(ns)
  Assert.equal(prof(db, ENCH).unsure, true, "a learned recipe without a name")
end

-- However the walk ends, no list is saved, and the marks are settled as in English.
local function testWalksInAnotherLanguage()
  for _, ending in ipairs(WALKS) do
    local ns, state, db = setup({ locale = "deDE" })
    prof(db, ENCH).unsure = true
    me(db).learnt = { [1] = true }
    walkTo(ending, ns, state)
    Assert.equal(db.catalog, nil, ending.what)
    Assert.equal(prof(db, ENCH).unsure, not ending.ends or nil, ending.what)
    Assert.equal(me(db).learnt, nil, ending.what)
  end
end

local function testRetail()
  local ns, state, db = setup({ flavor = "retail", unread = true })
  state.recipes[1].profession = UNLOADED
  walk(ns)
  Assert.equal(db.catalog, nil)
  Assert.equal(prof(db, ENCH).unsure, nil)
  Assert.equal(ns.Index.Current().cannot, nil)

  ns, state, db = setup({ flavor = "retail" })
  state.recipes[3] = enchant(3, nil, true)
  walk(ns)
  Assert.equal(prof(db, ENCH).unsure, nil)
  close()
  open()
  Assert.equal(ns.Slicer.IsRunning("read"), false, "a recipe without a name does not cost a second walk")

  -- Nor do a listed recipe without info and a changing list, and an empty name is stored as before.
  ns, state, db = setup({ flavor = "retail" })
  state.recipes[1].name = ""
  state.recipes[3] = enchant(3, "Enchant Bracer - Superior Agility", true)
  state.recipes[3].noInfo = true
  state.changing = true
  walk(ns)
  Assert.equal(me(db).recipes[1].name, "")
  Assert.equal(prof(db, ENCH).unsure, nil)
  state.changing = false
  Wow.fireEvent("TRADE_SKILL_LIST_UPDATE")
  Wow.runTimer(0)
  Assert.equal(ns.Slicer.IsRunning("read"), false, "no walk by an update of the same count")
  close()
  open()
  Assert.equal(ns.Slicer.IsRunning("read"), false, "no second walk")
end

return function()
  testFirstOpen()
  testForeignItemLink()
  testUnloadedLeftoverIsNotListed()
  testUnloadedLeftoverStaysWhereItIsStored()
  testUnloadedLeftoverMovesToItsWindow()
  testUnloadedLeftoverOnRetail()
  testAlreadyRead()
  testOtherWindowLeavesTheTexts()
  testChangedRecipe()
  testWalkOverASavedList()
  testEmptyListIsNotSaved()
  testNewRecipeAlertsAtOnce()
  testNewRecipeOfACutOffWalk()
  testClosedAtOnce()
  testClosedOverASavedList()
  testResumed()
  testAnotherCountStartsWithoutTheNotes()
  testCleanWalkClearsTheMarks()
  testLearnedDuringTheWalk()
  testNoLearnedRecipe()
  testLeftoverMakesItsProfessionUnsure()
  testUnnamedWalk()
  testNamelessRecipe()
  testNoNameKeepsTheStoredOne()
  testNamelessWithoutDoubt()
  testForgetsOtherProfessions()
  testAnotherLanguage()
  testWalksInAnotherLanguage()
  testRetail()
  Wow.reset()
end
