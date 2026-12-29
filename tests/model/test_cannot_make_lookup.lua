local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")

-- The Slicer job "lookup" (spec cannot-make §6.3).
local JOB = "lookup"
local ENCH = Fixture.ENCH
local STAMINA, CRUSADER = 1, 2
local NOW = 5000
local ALL_TEXTS = { [STAMINA] = "Increases stamina by 1.", [CRUSADER] = "Often heals the wielder." }

local function names()
  return { [STAMINA] = "Enchant Bracer - Minor Stamina", [CRUSADER] = "Enchant Weapon - Crusader" }
end

-- One enchanter who knows Minor Stamina; the saved list also has Crusader. Wow's build is "0".
local function setup(flavor, locale)
  local ns = Fixture.load(flavor or "forever")
  Wow.clock.time = NOW
  Wow.stub("GetLocale", function()
    return locale or "enUS"
  end)
  local Lookup = Fresh.require("Model.CannotMakeLookup")
  local db = ns.Defaults.Db()
  db.characters.Me = Fixture.character({ ENCH }, { [STAMINA] = { name = names()[STAMINA], prof = ENCH } })
  db.catalog = { [ENCH] = { build = "0", names = names(), texts = {} } }
  ns.Index.Configure(db, { ownKey = "Me" })
  Lookup.Configure(db)
  return ns, Lookup, db
end

-- Replaces Build by one that takes two steps and returns a new table per call.
local function twoStepBuilds(Lookup)
  local calls = {}
  Lookup.Build = function(db, opts, pause)
    local call = { db = db, opts = opts, lookup = {} }
    calls[#calls + 1] = call
    Wow.clock.profile = Wow.clock.profile + 3 -- past the Slicer's 2 ms budget
    pause(8)
    return call.lookup
  end
  return calls
end

local function runOneTick()
  table.remove(Wow.timers, 1).fn()
end

local function captureErrors()
  local reported = {}
  Wow.stub("geterrorhandler", function()
    return function(err)
      reported[#reported + 1] = err
    end
  end)
  return reported
end

local function testRebuildStartsTheJob()
  local ns, Lookup, db = setup()
  local calls = twoStepBuilds(Lookup)
  Lookup.Request()
  Assert.falsy(ns.Slicer.IsRunning(JOB), "no index yet: nothing to hang a lookup on")
  local index = ns.Index.Rebuild()
  Assert.truthy(ns.Slicer.IsRunning(JOB))
  Assert.equal(index.cannot, nil, "nil until the job ends")
  ns.Slicer.Drain()
  Assert.equal(#calls, 1)
  Assert.equal(calls[1].db, db)
  Assert.same(calls[1].opts, { build = "0", now = NOW })
  Assert.equal(index.cannot, calls[1].lookup)
end

local function testRequestKeepsTheOldOne()
  local ns, Lookup = setup()
  local calls = twoStepBuilds(Lookup)
  local index = ns.Index.Rebuild()
  ns.Slicer.Drain()
  Lookup.Request()
  runOneTick()
  Assert.equal(#calls, 2, "the second build is halfway")
  Assert.equal(index.cannot, calls[1].lookup)
  Lookup.Request()
  Assert.equal(index.cannot, calls[1].lookup, "a new start cancels the running one and keeps the lookup")
  ns.Slicer.Drain()
  Assert.equal(#calls, 3)
  Assert.equal(index.cannot, calls[3].lookup)
end

local function testResultGoesToItsOwnIndex()
  local ns, Lookup = setup()
  local calls = twoStepBuilds(Lookup)
  local first = ns.Index.Rebuild()
  runOneTick()
  local second = ns.Index.Rebuild()
  ns.Slicer.Drain()
  Assert.equal(first.cannot, nil, "a rebuild during the job starts it again for the new index")
  Assert.equal(second.cannot, calls[2].lookup)

  Lookup.Request()
  runOneTick()
  local other = {}
  ns.Index.Current = function()
    return other
  end
  ns.Slicer.Drain()
  Assert.equal(second.cannot, calls[2].lookup, "no longer current: the result is dropped")
  Assert.equal(other.cannot, nil, "and never hung on another index")
end

local function testDrop()
  local ns, Lookup = setup()
  local calls = twoStepBuilds(Lookup)
  local index = ns.Index.Rebuild()
  ns.Slicer.Drain()
  Lookup.Drop()
  Assert.equal(index.cannot, nil, "at once")
  ns.Slicer.Drain()
  Assert.equal(index.cannot, calls[2].lookup)
end

local function testCombat()
  local ns, Lookup = setup()
  local calls = twoStepBuilds(Lookup)
  local index = ns.Index.Rebuild()
  Wow.runTimers()
  Wow.combat = true
  Lookup.Request()
  Wow.runTimers()
  Assert.equal(index.cannot, calls[1].lookup, "the present lookup stays")
  Lookup.Drop()
  Wow.runTimers()
  Assert.equal(index.cannot, nil, "a learned recipe drops it in combat too")
  Wow.combat = false
  Wow.fireEvent("PLAYER_REGEN_ENABLED")
  Wow.runTimers()
  Assert.equal(index.cannot, calls[2].lookup)
end

-- Plan Review Focus 5: an error leaves no lookup, the lines alert, and the index keeps working. `change`
-- brings the saved list into its state after the lookup of before was built.
local function checkErrorLeavesNoLookup(what, isAnswered, change)
  local ns, Lookup, db = setup()
  local build = Lookup.Build
  local index = ns.Index.Rebuild()
  ns.Matcher.SetIndex(index)
  ns.Slicer.Drain()
  Assert.equal(ns.Matcher.MatchUngated("LF enchanter crusader"), nil)
  Assert.equal(ns.Matcher.lastStop, "cannotMake", "silent while the lookup is there")
  change(db)

  local reported = captureErrors()
  Lookup.Build = function(_, _, pause)
    Wow.clock.profile = Wow.clock.profile + 3
    pause(8)
    error("broken build")
  end
  Lookup.Request()
  ns.Slicer.Drain()
  Assert.equal(#reported, 1, what)
  Assert.truthy(string.find(tostring(reported[1]), "broken build", 1, true))
  Assert.equal(index.cannot, nil, what .. ": the older lookup goes too")
  Assert.equal(ns.Index.Current(), index, what)
  Assert.truthy(ns.Matcher.MatchUngated("LF enchanter crusader"), what .. ": the line alerts as today")

  Lookup.Build = build
  Lookup.Request()
  ns.Slicer.Drain()
  Assert.equal(index.cannot ~= nil, isAnswered, what .. ": the next job works")
end

local function testErrorLeavesNoLookup()
  checkErrorLeavesNoLookup("no list", false, function(db)
    db.catalog = nil
  end)
  checkErrorLeavesNoLookup("doubtful", false, function(db)
    db.characters.Me.professions[ENCH].unsure = true
  end)
  checkErrorLeavesNoLookup("loading", true, function(_) end)
  checkErrorLeavesNoLookup("ready", true, function(db)
    db.catalog[ENCH].texts = ALL_TEXTS
  end)
end

-- The read job stores recipes, and the list is replaced, between two steps of the real Build.
local function testRecipesStoredBetweenSteps()
  local ns, _, db = setup()
  local recipes = db.characters.Me.recipes
  for id = 100, 160 do
    recipes[id] = { name = "Enchant Boots - Test " .. id, prof = ENCH }
  end
  local reported = captureErrors()
  Wow.stub("debugprofilestop", function()
    Wow.clock.profile = Wow.clock.profile + 3
    return Wow.clock.profile
  end)
  local index = ns.Index.Rebuild()
  local id = 1000
  while ns.Slicer.IsRunning(JOB) do
    runOneTick()
    for _ = 1, 20 do -- enough to resize the table under a pairs walk
      id = id + 1
      recipes[id] = { name = "Enchant Boots - Test " .. id, prof = ENCH }
    end
    recipes[id - 1000 + 80] = nil
    local list = db.catalog[ENCH]
    list.names = ns.TableKit.CopyMap(list.names)
  end
  Assert.truthy(id > 1040, "the build took several steps")
  Assert.same(reported, {}, tostring(reported[1]))
  Assert.truthy(index.cannot.links[CRUSADER], "Crusader is still one nobody can make")
end

-- Spec cannot-make §8, "Characters": each of these edits asks for an index rebuild today; the lookup follows it.
-- texts: those of the saved list, none (Loading) or all (Ready).
local function testEditsReachTheLookup(texts)
  local ns, _, db = setup()
  db.catalog[ENCH].texts = texts
  local function silent(recipeID)
    ns.Index.Rebuild()
    ns.Slicer.Drain()
    local cannot = ns.Index.Current().cannot
    return cannot ~= nil and cannot.links[recipeID] ~= nil
  end
  local me = db.characters.Me
  Assert.equal(silent(CRUSADER), true)
  me.recipes[STAMINA].muted = true
  Assert.equal(silent(STAMINA), true, "muted")
  me.recipes[STAMINA].muted = nil
  Assert.equal(silent(STAMINA), false, "unmuted")

  local alt = Fixture.character({ ENCH }, {})
  alt.professions[ENCH].read = false
  db.characters.Alt = alt
  Assert.equal(silent(CRUSADER), false, "a character with an unread profession")
  alt.enabled = false
  Assert.equal(silent(CRUSADER), true, "switched off: the doubt ends")
  alt.enabled, alt.professions[ENCH].read = true, true
  alt.source, alt.importedAt = "import", NOW
  Assert.equal(silent(CRUSADER), false, "a fresh import with no recipe of the profession")
  alt.recipes[50] = { name = "Enchant Boots - Speed", prof = ENCH }
  Assert.equal(silent(CRUSADER), true, "a fresh import with recipes ends the doubt")
  Wow.clock.time = NOW + 604801
  Assert.equal(silent(CRUSADER), false, "older than 7 days at the next lookup job")
  alt.importedAt = Wow.clock.time
  Assert.equal(silent(CRUSADER), true, "a new import ends the doubt of the old one")
  alt.recipes[CRUSADER] = { name = names()[CRUSADER], prof = ENCH }
  Assert.equal(silent(CRUSADER), false, "its recipes count")
  db.characters.Alt = nil
  Assert.equal(silent(CRUSADER), true, "deleted")
  me.professions[ENCH] = nil
  Assert.equal(silent(CRUSADER), false, "nobody has the profession any more")
end

-- The same events, and a new game build, where nothing may be silenced: each leaves it so.
local function testEditsWithoutAnAnswer()
  local cases = {
    { "off", function(_) end, locale = "deDE" },
    {
      "no list",
      function(db)
        db.catalog = nil
      end,
    },
    {
      "a list of another build",
      function(db)
        db.catalog[ENCH].build = "9"
      end,
    },
    {
      "doubtful",
      function(db)
        db.characters.Me.professions[ENCH].unsure = true
      end,
    },
  }
  local edits = {
    {
      "muted",
      function(db)
        db.characters.Me.recipes[STAMINA].muted = true
      end,
    },
    {
      "unmuted",
      function(db)
        db.characters.Me.recipes[STAMINA].muted = nil
      end,
    },
    {
      "an import is stored",
      function(db)
        db.characters.Alt = Fixture.character({ ENCH }, { [50] = { name = "Enchant Boots - Speed", prof = ENCH } })
        db.characters.Alt.source, db.characters.Alt.importedAt = "import", NOW
      end,
    },
    {
      "the import is older than 7 days",
      function()
        Wow.clock.time = NOW + 604801
      end,
    },
    {
      "switched off",
      function(db)
        db.characters.Alt.enabled = false
      end,
    },
    {
      "deleted",
      function(db)
        db.characters.Alt = nil
      end,
    },
    {
      "a new game build",
      function()
        Wow.stub("GetBuildInfo", function()
          return "1.60.2", "70500", "Jan 5 2027", 16001
        end)
      end,
    },
  }
  for _, case in ipairs(cases) do
    local ns, _, db = setup("forever", case.locale)
    case[2](db)
    for _, edit in ipairs(edits) do
      local label = case[1] .. ", " .. edit[1]
      edit[2](db)
      ns.Index.Rebuild()
      Assert.equal(ns.Slicer.IsRunning(JOB), case.locale == nil, label .. ": the lookup job")
      ns.Slicer.Drain()
      Assert.equal(ns.Index.Current().cannot, nil, label)
    end
  end
end

local function testOnlyForeverInEnglish()
  local cases = {
    { "forever", "enUS", true },
    { "forever", "enGB", true },
    { "forever", "deDE", false },
    { "retail", "enUS", false },
    { "era", "enUS", false },
    { "mop", "enGB", false },
  }
  for _, case in ipairs(cases) do
    local label = case[1] .. " " .. case[2]
    local ns, Lookup = setup(case[1], case[2])
    local calls = twoStepBuilds(Lookup)
    Assert.equal(Lookup.IsOn(), case[3], label)
    local index = ns.Index.Rebuild()
    Lookup.Request()
    Lookup.Drop()
    Assert.equal(ns.Slicer.IsRunning(JOB), case[3], label)
    ns.Slicer.Drain()
    Assert.equal(#calls, case[3] and 1 or 0, label)
    Assert.equal(index.cannot ~= nil, case[3], label)
  end
  local _, Lookup = setup()
  Wow.stub("GetLocale", nil)
  Assert.equal(Lookup.IsOn(), false, "no GetLocale")
end

return function()
  testRebuildStartsTheJob()
  testRequestKeepsTheOldOne()
  testResultGoesToItsOwnIndex()
  testDrop()
  testCombat()
  testErrorLeavesNoLookup()
  testRecipesStoredBetweenSteps()
  testEditsReachTheLookup({})
  testEditsReachTheLookup(ALL_TEXTS)
  testEditsWithoutAnAnswer()
  testOnlyForeverInEnglish()
  Wow.reset()
end
