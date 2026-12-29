local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")
local Walk = require("tests.helpers.walk_fixture")

-- Walks of the Enchanting window that may have missed something the character can make (spec
-- cannot-make §5.2, "An incomplete walk"): each leaves a doubt, so every request alerts, and the next
-- complete walk ends it. A learned recipe without a name: test_catalog_walk.lua.
local BS, ENCH, COOKING = Walk.BS, Walk.ENCH, Walk.COOKING
local OWN_ENCH, OWN_BS, UNLOADED = Walk.OWN_ENCH, Walk.OWN_BS, Walk.UNLOADED
local REQUEST, BRACER, CRUSADER, STATS = Walk.REQUEST, Walk.BRACER, Walk.CRUSADER, Walk.STATS
local GREATER, SUPERIOR = "Enchant Bracer - Greater Agility", "Enchant Bracer - Superior Agility"
local WEAKER = "LF enchanter greater agility bracer" -- Superior answers it: no texts here, so any rank does
local setup, open, close, walk, tick = Walk.setup, Walk.open, Walk.close, Walk.walk, Walk.tick
local reopen, listUpdate = Walk.reopen, Walk.listUpdate
local enchant, prof, me, slowReads = Walk.enchant, Walk.prof, Walk.me, Walk.slowReads
local frame = Wow.runFrames

-- Superior Agility, the last or the first of the list, answers WEAKER; nobody knows Crusader.
local function agilityRecipes(superiorFirst)
  local superior = enchant(3, SUPERIOR, true)
  local list = { enchant(1, BRACER, true), enchant(4, GREATER, false), enchant(2, CRUSADER, false) }
  table.insert(list, superiorFirst and 1 or #list + 1, superior)
  return list, superior
end

local function expectDoubt(ns, db, what)
  Assert.equal(prof(db, ENCH).unsure, true, what)
  Fixture.expect(ns, WEAKER, "profession:333", what)
  Fixture.expect(ns, REQUEST, "profession:333", what)
end

local function expectComplete(ns, db, what)
  Assert.truthy(me(db).recipes[3], what)
  Assert.equal(prof(db, ENCH).unsure, nil, what)
  Fixture.expect(ns, WEAKER, "profession:333", what)
  Fixture.expect(ns, REQUEST, "stop:cannotMake", what)
end

-- The game lists a recipe and gives nothing for it, so nobody knows whether it is learned.
local function testListedWithoutInfo()
  local ns, state, db = setup()
  local superior
  state.recipes, superior = agilityRecipes()
  superior.noInfo = true
  walk(ns)
  expectDoubt(ns, db)
  superior.noInfo = nil
  reopen(ns)
  expectComplete(ns, db, "the next open walks again")
end

-- While the list is changing, `learned` may be old. The first update after it starts a new walk, with
-- the same count, also when the job still runs.
local function testListIsChanging()
  -- { what, changing when it opens, at the first step, at the second }, then whether the walk ends
  -- before the update.
  local cases = {
    { "at the open only", true, false, false, true },
    { "at the first step only", false, true, false, true },
    { "at a later step only", false, false, true, true },
    { "all the time", true, true, true, true },
    { "still running", true, true, true, false },
  }
  for _, case in ipairs(cases) do
    local what, atOpen, atFirst, atSecond, finishes = unpack(case)
    local ns, state, db = setup()
    local superior
    state.recipes, superior = agilityRecipes(true)
    superior.learned = false
    slowReads()
    state.changing = atOpen
    open()
    Assert.equal(ns.Slicer.IsRunning("read"), true, "an open reads at once")
    state.changing = atFirst
    tick()
    state.changing = atSecond
    tick() -- pays the time back
    tick()
    if finishes then
      ns.Slicer.Drain()
      expectDoubt(ns, db, what)
    end
    superior.learned = true
    state.changing = true
    listUpdate(ns)
    Assert.equal(me(db).recipes[3], nil, what .. ": an update while it changes starts nothing")
    state.changing = false
    listUpdate(ns)
    expectComplete(ns, db, what)
    listUpdate(ns)
    Assert.equal(ns.Slicer.IsRunning("read"), false, what)
  end
end

-- The same for a job its window cut off, by an open and by an update once a blocked window is free.
local function testChangingJobIsNotResumed()
  for _, isBlocked in ipairs({ false, true }) do
    local ns, state, db = setup()
    local superior
    state.recipes, superior = agilityRecipes(true)
    superior.learned = false
    if isBlocked then
      walk(ns)
      state.recipes[2].profession = UNLOADED -- so that the open walks again
      ns.ModernReader.ForgetReads()
      walk(ns)
    end
    slowReads()
    state.changing = true
    open()
    tick()
    state.guards.IsTradeSkillLinked = isBlocked
    if not isBlocked then
      close()
    end
    frame()
    Assert.equal(ns.Slicer.IsRunning("read"), false)
    state.changing, state.guards.IsTradeSkillLinked = false, false
    superior.learned = true
    state.recipes[2].profession = OWN_ENCH
    if isBlocked then
      listUpdate(ns)
    else
      walk(ns)
    end
    expectComplete(ns, db, isBlocked and "blocked" or "closed")
  end
end

-- A settled window opens again while its list is changing, and lists nothing yet or still the window
-- before. The walk stores nothing of its own profession, so the read before it must not count.
local function testNothingStoredWhileChanging()
  local smithList = { { id = 20, name = "Belt 20", learned = true, profession = OWN_BS } }
  for what, early in pairs({ ["nothing"] = {}, ["the window before"] = smithList }) do
    for how, readAgain in pairs({ ["an update"] = listUpdate, ["an open"] = reopen }) do
      local label = what .. ", " .. how
      local ns, state, db = setup()
      local list = agilityRecipes()
      state.recipes = list
      walk(ns)
      expectComplete(ns, db, label)
      state.recipes, state.changing = early, true
      reopen(ns)
      expectDoubt(ns, db, label)
      state.recipes, state.changing = list, false
      readAgain(ns)
      expectComplete(ns, db, label)
    end
  end
end

local KNOWN = { [1] = "LF enchanter health bracer", [2] = REQUEST, [3] = "LF enchanter superior agility bracer" }

-- Bracer Health, Crusader and Superior Agility are learned and none is stored; Stats is not learned.
local function threeLearned(flavor)
  local ns, state, db = setup({ flavor = flavor })
  state.recipes = { enchant(1, BRACER, true), enchant(2, CRUSADER, true), enchant(3, SUPERIOR, true), enchant(4, STATS, false) }
  me(db).recipes = {}
  slowReads()
  open()
  while me(db).recipes[2] == nil do
    tick()
  end
  Assert.equal(ns.Slicer.IsRunning("read"), true)
  return ns, state, db
end

local function expectAllStored(ns, db, what)
  for id, line in pairs(KNOWN) do
    Assert.truthy(me(db).recipes[id], what)
    Assert.equal(string.match(Fixture.outcome(ns, line), "^item") ~= nil, true, what .. ": " .. line)
  end
  Assert.equal(prof(db, ENCH).unsure, nil, what)
end

local function removeCharacter(ns, _, db)
  db.characters[Walk.char] = nil
  ns.ProfessionList.Refresh(db, Walk.char)
  ns.Index.RequestRebuild("crafter")
end

local function dropAndAddProfession(ns, state, db)
  local slot = state.slots[2]
  state.slots[2] = false
  ns.ProfessionList.Refresh(db, Walk.char)
  state.slots[2] = slot
  ns.ProfessionList.Refresh(db, Walk.char)
  ns.Index.RequestRebuild("professions")
end

-- What a cut-off or running walk stored is gone when the window opens again. A record that is only
-- rebuilt keeps it, and the walk goes on.
local function testStoredRecipesGoneAtTheOpen()
  for _, flavor in ipairs({ "forever", "retail" }) do
    for name, remove in pairs({ character = removeCharacter, profession = dropAndAddProfession }) do
      for _, noticed in ipairs({ true, false }) do
        local what = flavor .. ", " .. name .. (noticed and ", cut off" or ", still running")
        local ns, state, db = threeLearned(flavor)
        close()
        if noticed then
          frame()
        end
        Assert.equal(ns.Slicer.IsRunning("read"), not noticed, what)
        remove(ns, state, db)
        walk(ns)
        expectAllStored(ns, db, what)
        if flavor == "forever" then
          Fixture.expect(ns, "LF enchanter stats to chest", "stop:cannotMake", what)
        end
      end
    end
  end

  local ns, _, db = threeLearned()
  close()
  frame()
  ns.ProfessionList.Refresh(db, Walk.char)
  local asked = {}
  local api = _G["C_TradeSkillUI"]
  local original = api.GetRecipeInfo
  rawset(api, "GetRecipeInfo", function(id)
    asked[#asked + 1] = id
    return original(id)
  end)
  walk(ns)
  Assert.same(asked, { 3, 4 }, "resumed")
  expectAllStored(ns, db, "rebuilt record")
end

-- The same while the walk goes on: it ends without them, so in doubt, and the next open finds them.
local function testStoredRecipesGoneDuringTheWalk()
  for _, flavor in ipairs({ "forever", "retail" }) do
    for name, remove in pairs({ character = removeCharacter, profession = dropAndAddProfession }) do
      local what = flavor .. ", " .. name
      local ns, state, db = threeLearned(flavor)
      remove(ns, state, db)
      ns.Slicer.Drain()
      Assert.equal(me(db).recipes[2], nil, what)
      Assert.equal(prof(db, ENCH).unsure, flavor == "forever" or nil, what)
      Fixture.expect(ns, REQUEST, "profession:333", what)
      reopen(ns)
      expectAllStored(ns, db, what)
    end
  end
end

local function learn(isInside)
  Wow.stub("IsInInstance", isInside and function()
    return true, "party"
  end or nil)
  Wow.fireEvent("NEW_RECIPE_LEARNED", 3)
  Wow.stub("IsInInstance", nil)
end

-- The walk passed Superior Agility before it was learned and has stored nothing yet, so nothing it stored
-- is missing. The learned recipe and its mark go with the old record: only the walk knows of the learn.
local function testLearnedRecipeGoneWithTheRecord()
  -- { what, whether the window closes, whether it is learned in an instance }
  local cases = { { "cut off", true, false }, { "cut off, instance", true, true }, { "still running", false, false } }
  for name, remove in pairs({ character = removeCharacter, profession = dropAndAddProfession }) do
    for _, case in ipairs(cases) do
      local what = name .. ", " .. case[1]
      local ns, state, db = setup()
      Fresh.require("Professions.LearnWatcher").Install()
      local superior
      state.recipes, superior = agilityRecipes(true)
      superior.learned = false
      slowReads()
      open()
      tick()
      if case[2] then
        close()
        frame()
      end
      learn(case[3])
      superior.learned = true
      remove(ns, state, db)
      if case[2] then
        open()
      end
      ns.Slicer.Drain()
      Assert.equal(me(db).recipes[3], nil, what .. ": the walk goes on after it")
      expectDoubt(ns, db, what)
      reopen(ns)
      expectComplete(ns, db, what)
    end
  end
end

-- Blacksmithing was read, then its record is lost and the walk of the Enchanting window stores a
-- leftover of it: that doubt came after the read, so the next open of its window walks again.
local function testDoubtAfterTheRead()
  local ns, state, db = setup()
  local request = "LF blacksmith truesilver breastplate"
  local belt = { id = 20, name = "Belt 20", learned = true, profession = OWN_BS }
  local smithList = { belt, { id = 21, name = "Truesilver Breastplate", learned = false, profession = OWN_BS } }
  state.base, state.recipes = BS, smithList
  walk(ns)
  Fixture.expect(ns, request, "stop:cannotMake")
  removeCharacter(ns, state, db)
  state.base, state.recipes = ENCH, agilityRecipes()
  table.insert(state.recipes, belt)
  reopen(ns)
  Assert.equal(prof(db, BS).unsure, true)
  Fixture.expect(ns, request, "profession:164")
  state.base, state.recipes = BS, smithList
  reopen(ns)
  Assert.equal(prof(db, BS).unsure, nil)
  Fixture.expect(ns, request, "stop:cannotMake")
end

-- The Enchanting window was read, then its record is lost. The read before counts no more, also when the
-- new record got some recipes since: from a walk that another window's walk replaced, or as leftovers of
-- the Blacksmithing window, which mark it as read too.
local function testReadBeforeTheRecordWasLost()
  -- { what, whether Superior Agility is first in the list, the last recipe the cut-off walk stores,
  -- whether the Blacksmithing window still lists Bracer Health }
  local cases = {
    { "one recipe stored", false, 1, false },
    { "all learned ones stored", true, 1, false },
    { "a leftover only", false, nil, true },
  }
  for _, flavor in ipairs({ "forever", "retail" }) do
    for name, remove in pairs({ character = removeCharacter, profession = dropAndAddProfession }) do
      for _, case in ipairs(cases) do
        local label, superiorFirst, lastStored, hasLeftover = unpack(case, 1, 4)
        local what = flavor .. ", " .. name .. ", " .. label
        local ns, state, db = setup({ flavor = flavor })
        local list = agilityRecipes(superiorFirst)
        local smithList = { { id = 20, name = "Belt 20", learned = true, profession = OWN_BS } }
        state.recipes = list
        walk(ns)
        state.base, state.recipes = BS, smithList
        reopen(ns)
        remove(ns, state, db)
        slowReads()
        state.base, state.recipes = ENCH, list
        if lastStored then
          open()
          while me(db).recipes[lastStored] == nil do
            tick()
          end
          Assert.equal(ns.Slicer.IsRunning("read"), true, what)
        end
        smithList[2] = hasLeftover and enchant(1, BRACER, true) or nil
        state.base, state.recipes = BS, smithList
        walk(ns)
        state.base, state.recipes = ENCH, list
        reopen(ns)
        Assert.truthy(me(db).recipes[1], what)
        Assert.truthy(me(db).recipes[3], what)
        Assert.equal(prof(db, ENCH).read, true, what)
        Assert.equal(string.match(Fixture.outcome(ns, KNOWN[3]), "^item") ~= nil, true, what)
        if flavor == "forever" then
          expectComplete(ns, db, what)
        end
      end
    end
  end
end

-- The walk of the Enchanting window stored a leftover of Blacksmithing, which the character then drops.
local function testOtherProfessionDroppedDuringTheWalk()
  local ns, state, db = setup()
  state.recipes = agilityRecipes()
  table.insert(state.recipes, 1, { id = 20, name = "Belt 20", learned = true, profession = OWN_BS })
  slowReads()
  open()
  tick()
  Assert.truthy(me(db).recipes[20])
  state.slots[1] = false
  ns.ProfessionList.Refresh(db, Walk.char)
  ns.Slicer.Drain()
  Assert.equal(me(db).recipes[20], nil)
  expectDoubt(ns, db)
  reopen(ns)
  expectComplete(ns, db)
end

-- The walk itself drops a recipe it stored, once the game says that it is of Cooking.
local function testForeignDropIsNoLoss()
  local ns, state, db = setup()
  state.recipes = agilityRecipes()
  local bread = enchant(9, "Spice Bread", true, UNLOADED)
  table.insert(state.recipes, 1, bread)
  slowReads()
  open()
  tick()
  Assert.equal(me(db).recipes[9].prof, ENCH)
  bread.profession = { professionID = 2873, parentProfessionID = COOKING }
  ns.Slicer.Drain()
  Assert.equal(me(db).recipes[9], nil)
  expectComplete(ns, db)
end

return function()
  testListedWithoutInfo()
  testListIsChanging()
  testChangingJobIsNotResumed()
  testNothingStoredWhileChanging()
  testStoredRecipesGoneAtTheOpen()
  testStoredRecipesGoneDuringTheWalk()
  testLearnedRecipeGoneWithTheRecord()
  testDoubtAfterTheRead()
  testReadBeforeTheRecordWasLost()
  testOtherProfessionDroppedDuringTheWalk()
  testForeignDropIsNoLoss()
  Wow.reset()
end
