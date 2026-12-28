local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")
local ProfessionsRetail = require("tests.helpers.professions_retail")
local CatalogFixture = require("tests.helpers.catalog_fixture")

local EVENT = "NEW_RECIPE_LEARNED"
local BS, ENCH, COOKING = 164, 333, 185
local CHAR = "Me-Realm" -- setup changes it to "Me" on Forever, whose keys carry no realm

-- "Me-Realm" knows Blacksmithing and Enchanting. Recipes are not `learned` yet, as inside the event.
-- withoutDb: the reader is installed before the saved data loaded. locale: the client language, English
-- by default. The "cannot make" modules are configured on Forever only, as in the game.
local function setup(flavor, withoutDb, locale)
  local ns = Fixture.load(flavor)
  Wow.stub("UnitName", function()
    return "Me"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return "Realm"
  end)
  local state = ProfessionsRetail.install({
    slots = { { name = "Blacksmithing", skillLine = BS }, { name = "Enchanting", skillLine = ENCH } },
  })
  ns.PlayerName.Init()
  CHAR = ns.PlayerName.Own()
  local db = ns.Defaults.Db()
  Fresh.require("Professions.ProfessionList").Refresh(db, CHAR)
  Fresh.require("Professions.BindLookup")
  Fresh.require("Professions.RecipeStore")
  ns.Index.Configure(db, {})
  ns.Index.OnRebuilt(ns.Matcher.SetIndex)
  CatalogFixture.load(ns, flavor == "forever" and db or nil, locale)
  Fresh.require("Professions.ReadJob")
  local ModernReader = Fresh.require("Professions.ModernReader")
  local LearnWatcher = Fresh.require("Professions.LearnWatcher")
  local run = { builds = 0, reasons = {} }
  ns.Index.OnRebuilt(function()
    run.builds = run.builds + 1
    run.reasons[#run.reasons + 1] = ns.Index.lastReason
  end)
  ModernReader.Install(not withoutDb and db or nil)
  LearnWatcher.Install()
  return ns, state, LearnWatcher, db, run
end

local function recipe(id, profession)
  return { id = id, name = "Recipe " .. id, item = 1000 + id, profession = profession or { professionID = 2872, parentProfessionID = BS } }
end

-- Makes the recipe-to-profession lookup raise `message`: proves a handler stopped before it.
local function trapProfessionApi(message)
  rawset(_G["C_TradeSkillUI"], "GetProfessionInfoByRecipeID", function()
    error(message)
  end)
end

-- Each recipe read costs 3 ms of the frame budget, so a read spans several Slicer ticks.
local function slowReads()
  local api = _G["C_TradeSkillUI"]
  local original = api.GetRecipeInfo
  rawset(api, "GetRecipeInfo", function(id)
    Wow.clock.profile = Wow.clock.profile + 3
    return original(id)
  end)
end

local function inInstance(inside)
  Wow.stub("IsInInstance", inside and function()
    return true, "party"
  end or nil)
end

local HEALTH, GREATER, SUPERIOR = "Enchant Bracer - Health", "Enchant Bracer - Greater Agility", "Enchant Bracer - Superior Agility"
local CRUSADER = "Enchant Weapon - Crusader"
local WEAKER, OTHER_REQUEST = "LF enchanter greater agility bracer", "LF enchanter crusader"
local SILENT, ALERTS = "stop:cannotMake", "profession:333"

-- On Forever, both windows read before: "Me" knows Bracer - Health, and the saved list has two
-- better enchants without texts, so any rank answers. WEAKER is silenced until something is learned.
-- opts: { locale, noList, names }, names being another saved list of Enchanting.
local function markSetup(opts)
  opts = opts or {}
  local ns, state, _, db = setup("forever", nil, opts.locale)
  local me = db.characters[CHAR]
  me.professions[BS].read, me.professions[ENCH].read = true, true
  me.recipes[1] = { name = HEALTH, prof = ENCH }
  if not opts.noList then
    ns.RecipeCatalog.Save(ENCH, opts.names or { [1] = HEALTH, [2] = GREATER, [3] = SUPERIOR })
    ns.RecipeCatalog.Save(BS, { [20] = "Sim Plate Belt" })
  end
  ns.Index.Rebuild()
  ns.Slicer.Drain()
  return ns, state, me
end

local function learnable(state, id, name, profession)
  state.recipes[#state.recipes + 1] = { id = id, name = name, profession = { professionID = profession or ENCH } }
end

local function learn(recipeID, inside)
  inInstance(inside)
  Wow.fireEvent(EVENT, recipeID)
  inInstance(false)
end

local function expectUnsure(me, expected, message)
  Assert.same({ me.professions[BS].unsure == true, me.professions[ENCH].unsure == true }, { expected, expected }, message)
end

-- A better enchant is learned, and the weaker one is asked for before any window is opened.
local function listedCases()
  -- In an instance: the mark alone makes it alert.
  local ns, state, me = markSetup()
  learnable(state, 3, SUPERIOR)
  Fixture.expect(ns, WEAKER, SILENT)
  trapProfessionApi("a learn in an instance reached the API")
  learn(3, true)
  Assert.same(me.learnt, { [3] = true })
  Assert.equal(me.recipes[3], nil)
  Assert.equal(ns.Index.Current().cannot, nil, "dropped at once, before the new lookup is ready")
  expectUnsure(me, false, "listed: its name is known")
  ns.Slicer.Drain()
  Assert.truthy(ns.Index.Current().cannot, "the new lookup is in place")
  Fixture.expect(ns, WEAKER, ALERTS)
  Fixture.expect(ns, "LF enchanter superior agility bracer", ALERTS)

  -- Outside: stored, so its mark is cleared again.
  ns, state, me = markSetup()
  learnable(state, 3, SUPERIOR)
  learn(3)
  Assert.truthy(me.recipes[3])
  Assert.equal(me.learnt and me.learnt[3], nil)
  expectUnsure(me, false)
  Assert.equal(ns.Index.Current().cannot, nil)
  ns.Slicer.Drain()
  Fixture.expect(ns, WEAKER, ALERTS)

  -- Listed but not readable yet (no name): only the mark.
  _, _, me = markSetup()
  learn(3)
  Assert.same(me.learnt, { [3] = true })
  expectUnsure(me, false)
end

local function unlistedCases()
  -- Neither stored nor listed: in doubt, outside after the read and in an instance at once.
  for _, inside in ipairs({ false, true }) do
    local ns, _, me = markSetup()
    learn(404, inside)
    Assert.same(me.learnt, { [404] = true })
    expectUnsure(me, true)
    ns.Slicer.Drain()
    Fixture.expect(ns, WEAKER, ALERTS)
  end

  -- Not listed, but stored by the read (no list saved yet): no doubt.
  local _, state, me = markSetup({ noList = true })
  learnable(state, 3, SUPERIOR)
  learn(3)
  Assert.truthy(me.recipes[3])
  expectUnsure(me, false)
end

local function walkWindow(ns, state, base, recipes)
  Wow.fireEvent("TRADE_SKILL_CLOSE")
  state.base, state.recipes = base, recipes
  Wow.fireEvent("TRADE_SKILL_SHOW")
  ns.Slicer.Drain()
end

local function row(id, name, learned, professionKey)
  return { id = id, name = name, learned = learned, profession = { professionID = professionKey } }
end

local function enchants()
  return { row(1, HEALTH, true, ENCH), row(2, GREATER, false, ENCH), row(3, SUPERIOR, true, ENCH), row(4, CRUSADER, false, ENCH) }
end

local UNLISTED_SUPERIOR = { [1] = HEALTH, [2] = GREATER, [4] = CRUSADER }

-- Learned, in no list, and its name has not loaded: nothing is stored, and a name stored before is
-- kept. One stored empty by an older version names nothing.
local function emptyNameCases()
  for _, stored in ipairs({ false, "", SUPERIOR }) do
    local ns, state, me = markSetup({ names = UNLISTED_SUPERIOR })
    me.recipes[3] = stored and { name = stored, prof = ENCH } or nil
    learnable(state, 3, "")
    learn(3)
    Assert.equal(me.recipes[3] and me.recipes[3].name, stored or nil, "not overwritten")
    expectUnsure(me, stored ~= SUPERIOR)
    ns.Slicer.Drain()
    Fixture.expect(ns, WEAKER, ALERTS)

    walkWindow(ns, state, ENCH, enchants())
    Assert.equal(me.professions[ENCH].unsure, nil)
    Assert.same({ me.recipes[3].name, me.learnt }, { SUPERIOR })
    Fixture.expect(ns, WEAKER, ALERTS, "it answers the weaker one")
    Fixture.expect(ns, OTHER_REQUEST, SILENT, "the walk ended the doubt")
  end
end

-- Learned with the Blacksmithing window open, which lists it. When its own lookup names no profession
-- it is stored there on a guess, and only a list can tell that it is no enchant.
local function guessedCases()
  local cases = {
    -- { what, what the lookup says, a saved list has it, doubt }
    { "not loaded", 0, false, true },
    { "a bare skill line", 2909, false, true },
    { "not loaded, listed", 0, true, false },
    { "named the window", BS, false, false },
    { "named the other profession", ENCH, false, false },
  }
  for _, case in ipairs(cases) do
    local what, professionKey, listed, doubt = unpack(case)
    local ns, state, me = markSetup({ names = not listed and UNLISTED_SUPERIOR or nil })
    local belt = row(20, "Sim Plate Belt", true, BS)
    walkWindow(ns, state, BS, { belt })
    learnable(state, 3, SUPERIOR, professionKey)
    learn(3)
    Assert.equal(me.recipes[3].prof, professionKey == ENCH and ENCH or BS, what)
    expectUnsure(me, doubt, what)
    ns.Slicer.Drain()
    Fixture.expect(ns, WEAKER, professionKey == BS and SILENT or ALERTS, what)

    walkWindow(ns, state, ENCH, enchants())
    walkWindow(ns, state, BS, { belt })
    expectUnsure(me, false, what .. ", both windows walked")
    Assert.equal(me.recipes[3].prof, ENCH, what)
    Fixture.expect(ns, WEAKER, ALERTS, what)
    Fixture.expect(ns, OTHER_REQUEST, SILENT, what)
  end
end

-- A recipe the game assigns to a profession Craft Alert stores nothing of leaves no doubt and no
-- mark. One it cannot name does, and so does any in an instance, where the game is not asked.
local function otherProfessionCases()
  local cases = {
    { COOKING, false, false },
    { 129, false, false },
    { 356, false, false },
    { 186, false, false },
    { 40, false, false },
    { 0, false, true },
    { COOKING, true, true },
  }
  for _, case in ipairs(cases) do
    local profession, inside, doubt = unpack(case)
    local ns, state, me = markSetup()
    learnable(state, 405, "Spice Bread", profession)
    learn(405, inside)
    expectUnsure(me, doubt, "profession " .. profession)
    Assert.same(me.learnt, doubt and { [405] = true } or nil, "mark, profession " .. profession)
    ns.Slicer.Drain()
    Fixture.expect(ns, WEAKER, doubt and ALERTS or SILENT)
  end
end

-- A secret ID puts all in doubt. Nothing is stored under it, and no API is asked.
local function secretCases()
  for _, inside in ipairs({ false, true }) do
    local ns, _, me = markSetup()
    trapProfessionApi("a secret recipeID reached the API")
    learn(Wow.secret(3), inside)
    Assert.equal(me.learnt, nil)
    expectUnsure(me, true)
    ns.Slicer.Drain()
    Fixture.expect(ns, WEAKER, ALERTS)
  end
end

local function checkOffCases()
  -- Another language: the marks are kept, no lookup is built.
  local ns, _, me = markSetup({ locale = "deDE", noList = true })
  learn(404)
  Assert.same(me.learnt, { [404] = true })
  expectUnsure(me, true)
  ns.Slicer.Drain()
  Assert.equal(ns.Index.Current().cannot, nil)

  -- Retail: neither mark, whatever is learned.
  local _, _, _, db = setup("retail")
  learn(404)
  learn(Wow.secret(1))
  Assert.equal(db.characters[CHAR].learnt, nil)
  expectUnsure(db.characters[CHAR], false)
end

return function()
  for _, flavor in ipairs({ "retail", "forever" }) do
    local ns, state, LearnWatcher, db, run = setup(flavor)
    Assert.truthy(Wow.frames[1]:IsEventRegistered(EVENT), flavor)

    -- A learn adds the recipe, listening, through the parent profession (never `learned`).
    state.recipes = { recipe(1) }
    Wow.fireEvent(EVENT, 1)
    Assert.equal(LearnWatcher.lastStored, true)
    Assert.same(db.characters[CHAR].recipes[1], { item = 1001, name = "Recipe 1", prof = BS, line = 2872 })
    Assert.equal(Wow.pendingTimers(0), 1)
    Wow.runTimers()
    Assert.same(run.reasons, { "learn" })
    Assert.truthy(ns.Index.Current().itemIndex[1001], "the new recipe is in the index")

    -- A profession without a parent is its own key.
    state.recipes[2] = recipe(2, { professionID = ENCH })
    Wow.fireEvent(EVENT, 2)
    Assert.equal(db.characters[CHAR].recipes[2].prof, ENCH)

    -- A profession the character does not store (Cooking) and an unknown recipe store nothing.
    state.recipes[3] = recipe(3, { professionID = COOKING })
    Wow.fireEvent(EVENT, 3)
    Assert.equal(LearnWatcher.lastStored, false)
    Assert.equal(db.characters[CHAR].recipes[3], nil)
    Wow.fireEvent(EVENT, 404)
    Assert.equal(LearnWatcher.lastStored, false)
  end

  -- With a stored profession's window open, a learn the window lists answered with a bare skill
  -- line the character does not store (no parent) belongs to the window, as in the window read;
  -- a parented unstored answer is still skipped, a recipe the window does not list borrows no
  -- key, and a blocked or closed window lends no key.
  local _, state, LearnWatcher, db = setup()
  state.base = BS
  Wow.fireEvent("TRADE_SKILL_SHOW")
  local bareCooking = recipe(5, { professionID = COOKING })
  bareCooking.unlisted = true
  local unloaded = recipe(6, { professionID = 0 })
  unloaded.unlisted = true
  state.recipes = {
    recipe(1, { professionID = 2872 }),
    recipe(2, { professionID = 2872, parentProfessionID = COOKING }),
    recipe(3, { professionID = 2872 }),
    recipe(4, { professionID = 2872 }),
    bareCooking,
    unloaded,
  }
  Wow.fireEvent(EVENT, 1)
  Assert.equal(LearnWatcher.lastStored, true, "a bare skill line proves no other profession")
  Assert.equal(db.characters[CHAR].recipes[1].prof, BS)
  Wow.fireEvent(EVENT, 2)
  Assert.equal(LearnWatcher.lastStored, false, "a parented unstored answer")
  Assert.equal(db.characters[CHAR].recipes[2], nil)
  Wow.fireEvent(EVENT, 5)
  Assert.equal(LearnWatcher.lastStored, false, "a bare Cooking learn the window does not list")
  Assert.equal(db.characters[CHAR].recipes[5], nil)
  Wow.fireEvent(EVENT, 6)
  Assert.equal(LearnWatcher.lastStored, false, "an unloaded answer the window does not list")
  Assert.equal(db.characters[CHAR].recipes[6], nil)
  state.guards.IsTradeSkillLinked = true
  Wow.fireEvent(EVENT, 3)
  Assert.equal(LearnWatcher.lastStored, false, "a linked window is somebody else's")
  state.guards.IsTradeSkillLinked = nil
  Wow.fireEvent("TRADE_SKILL_CLOSE")
  Wow.fireEvent(EVENT, 4)
  Assert.equal(LearnWatcher.lastStored, false, "no window to fall back to")
  Assert.equal(db.characters[CHAR].recipes[4], nil)

  -- A learn with the window open before the saved data loaded reads no data and stores nothing.
  _, state, LearnWatcher = setup(nil, true)
  state.base = BS
  Wow.fireEvent("TRADE_SKILL_SHOW")
  state.recipes = { recipe(1, { professionID = 2872 }) }
  Wow.fireEvent(EVENT, 1)
  Assert.equal(LearnWatcher.lastStored, false, "no saved data yet")

  -- A secret recipe ID is ignored before anything else is called.
  local run
  _, state, LearnWatcher, db, run = setup()
  state.recipes = { recipe(1) }
  trapProfessionApi("a secret recipeID reached the API")
  Wow.fireEvent(EVENT, Wow.secret(1))
  Assert.equal(LearnWatcher.lastStored, false)
  Assert.same(db.characters[CHAR].recipes, {})
  Assert.equal(Wow.pendingTimers(0), 0)
  Assert.equal(run.builds, 0)

  -- Bulk learning (Review Focus 4): 30 learns before the timers run → one rebuild.
  _, state, _, db, run = setup()
  for id = 1, 30 do
    state.recipes[id] = recipe(id)
  end
  for id = 1, 30 do
    Wow.fireEvent(EVENT, id)
  end
  Assert.equal(Wow.pendingTimers(0), 1, "one pending C_Timer.After")
  Wow.runTimers()
  Assert.equal(run.builds, 1)
  for id = 1, 30 do
    Assert.truthy(db.characters[CHAR].recipes[id], "recipe " .. id)
  end

  -- In an instance a learn calls no profession API and stores nothing.
  _, state, LearnWatcher, db, run = setup()
  state.recipes = { recipe(1) }
  trapProfessionApi("a learn in an instance reached the API")
  Wow.stub("IsInInstance", function()
    return true, "party"
  end)
  LearnWatcher.lastStored = nil
  Wow.fireEvent(EVENT, 1)
  Assert.equal(LearnWatcher.lastStored, nil, "the handler stopped first")
  Assert.same(db.characters[CHAR].recipes, {})
  Assert.equal(run.builds, 0)
  Wow.stub("IsInInstance", nil)

  -- A learn the reader could not store (its data not loaded yet) is stored by the next open
  -- of the window: a learn keeps the count the same, so it must not let that open skip the walk.
  local ns
  ns, state, LearnWatcher, db = setup()
  state.base = BS
  state.recipes = { recipe(1), recipe(2) }
  state.recipes[1].learned = true
  Wow.fireEvent("TRADE_SKILL_SHOW")
  ns.Slicer.Drain()
  Assert.truthy(db.characters[CHAR].recipes[1])
  Assert.equal(db.characters[CHAR].recipes[2], nil, "not learned yet")
  state.recipes[2].learned = true
  state.recipes[2].name = nil
  Wow.fireEvent(EVENT, 2)
  Assert.equal(LearnWatcher.lastStored, false, "no name yet")
  state.recipes[2].name = "Recipe 2"
  Wow.fireEvent("TRADE_SKILL_SHOW")
  Assert.equal(ns.Slicer.IsRunning("read"), true, "the open after a learn reads")
  ns.Slicer.Drain()
  Assert.truthy(db.characters[CHAR].recipes[2])

  -- A learn while a read runs, after the walk passed that recipe: the read that finishes after
  -- the learn must not let the next open skip the walk.
  ns, state, LearnWatcher, db = setup()
  state.base = BS
  state.recipes = { recipe(1), recipe(2), recipe(3), recipe(4) }
  for _, id in ipairs({ 1, 3, 4 }) do
    state.recipes[id].learned = true
  end
  slowReads()
  Wow.fireEvent("TRADE_SKILL_SHOW")
  for _ = 1, 3 do
    table.remove(Wow.timers, 1).fn()
  end
  Assert.equal(ns.Slicer.IsRunning("read"), true, "the read is still walking")
  state.recipes[2].learned = true
  state.recipes[2].name = nil
  Wow.fireEvent(EVENT, 2)
  Assert.equal(LearnWatcher.lastStored, false, "no name yet")
  ns.Slicer.Drain()
  Assert.equal(db.characters[CHAR].recipes[2], nil, "the walk passed it before the learn")
  state.recipes[2].name = "Recipe 2"
  Wow.fireEvent("TRADE_SKILL_CLOSE")
  Wow.fireEvent("TRADE_SKILL_SHOW")
  Assert.equal(ns.Slicer.IsRunning("read"), true, "the open after a learn mid-read reads")
  ns.Slicer.Drain()
  Assert.truthy(db.characters[CHAR].recipes[2])

  -- A learn in an instance stores nothing, so the next open outside reads.
  ns, state, _, db = setup()
  state.base = BS
  state.recipes = { recipe(1), recipe(2) }
  state.recipes[1].learned = true
  Wow.fireEvent("TRADE_SKILL_SHOW")
  ns.Slicer.Drain()
  Wow.fireEvent("TRADE_SKILL_CLOSE")
  Wow.stub("IsInInstance", function()
    return true, "party"
  end)
  state.recipes[2].learned = true
  Wow.fireEvent(EVENT, 2)
  Wow.stub("IsInInstance", nil)
  Wow.fireEvent("TRADE_SKILL_SHOW")
  Assert.equal(ns.Slicer.IsRunning("read"), true, "the open after a learn in an instance reads")
  ns.Slicer.Drain()
  Assert.truthy(db.characters[CHAR].recipes[2])

  -- What a learn leaves behind for the check of recipes nobody can make.
  listedCases()
  unlistedCases()
  emptyNameCases()
  guessedCases()
  otherProfessionCases()
  secretCases()
  checkOffCases()
end
