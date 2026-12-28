local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")
local CatalogFixture = require("tests.helpers.catalog_fixture")
local ProfessionsRetail = require("tests.helpers.professions_retail")

-- Professions/RecipeTexts (spec cannot-make §6.2, §8), over the real RecipeCatalog.
local ENCH = 333
local NAMES = {
  [1] = "Enchant Weapon - Crusader",
  [2] = "Enchant Bracer - Superior Strength",
  [3] = "Enchant Boots - Greater Agility",
  [4] = "Runed Arcanite Rod", -- no enchant: never asked for
  [5] = "Enchanted Leather",
}
local CRUSADER = "Permanently enchant a melee weapon to often increase Strength by 100 for 15 sec."
local STRENGTH = "Permanently enchant bracers to increase Strength by 9."
local AGILITY = "Permanently enchant boots to increase Agility by 7."
local frame, delays = Wow.runFrames, Wow.delays

-- opts: { flavor, locale, noSpellApi, noNewTimer }. Only the lookup request is replaced, to count it.
local function setup(opts)
  opts = opts or {}
  local ns = Fixture.load(opts.flavor or "forever")
  Wow.stub("UnitName", function()
    return "Me"
  end)
  local state = ProfessionsRetail.install({ slots = { { name = "Enchanting", skillLine = ENCH } }, base = ENCH, texts = {} })
  if opts.noSpellApi then
    Wow.stub("C_Spell", nil)
  end
  if not opts.noNewTimer then
    Wow.newTimers()
  end
  ns.PlayerName.Init()
  local db = ns.Defaults.Db()
  Fresh.require("Professions.ProfessionList").Refresh(db, ns.PlayerName.Own())
  ns.Index.Configure(db, {})
  CatalogFixture.load(ns, db, opts.locale)
  local run = { lookups = 0 }
  ns.CannotMakeLookup.Request = function()
    run.lookups = run.lookups + 1
  end
  ns.RecipeCatalog.Save(ENCH, NAMES)
  run.lookups = 0
  return ns, state, db, run
end

local function sorted(list)
  local result = {}
  for i, value in ipairs(list) do
    result[i] = value
  end
  table.sort(result)
  return result
end

-- One frame of the Slicer.
local function tick()
  Assert.equal(Wow.runTimer(0), true, "a frame is queued")
end

local function fire(delay)
  Assert.equal(Wow.pendingTimers(delay), 1, "timers of " .. delay .. " s")
  Wow.runTimer(delay)
end

local function inInstance(inside)
  Wow.stub("IsInInstance", inside and function()
    return true, "party"
  end or nil)
end

local function testTextsArriveLate()
  local ns, state, db, run = setup()
  Assert.equal(ns.RecipeTexts.PROFESSION, ENCH)
  ns.RecipeTexts.Queue()
  frame()
  Assert.same(sorted(state.textRequests), { 1, 2, 3 }, "enchants only")
  Assert.same(db.catalog[ENCH].texts, {})
  Assert.equal(run.lookups, 0, "nothing saved, no lookup job")
  Assert.same(delays(), { 1 })

  state.texts[1] = CRUSADER
  fire(1)
  frame()
  Assert.same(db.catalog[ENCH].texts, { [1] = CRUSADER })
  Assert.equal(run.lookups, 1)
  Assert.same(delays(), { 5 })

  state.texts[2], state.texts[3] = STRENGTH, AGILITY
  fire(5)
  frame()
  Assert.same(db.catalog[ENCH].texts, { [1] = CRUSADER, [2] = STRENGTH, [3] = AGILITY })
  Assert.equal(run.lookups, 2, "once per pass, not once per text")
  Assert.same(delays(), {}, "nothing missing: no timer")

  local requests = #state.textRequests
  ns.RecipeTexts.Queue()
  Assert.equal(ns.Slicer.IsRunning("texts"), false, "nothing missing: no job")
  frame()
  Assert.equal(#state.textRequests, requests, "nothing missing: no pass")
end

local function testStopsAfterTheFourthPass()
  local ns, state, _, run = setup()
  ns.RecipeTexts.Queue()
  for _, delay in ipairs({ 1, 5, 30 }) do
    frame()
    Assert.same(delays(), { delay })
    fire(delay)
  end
  frame()
  Assert.same(delays(), {}, "stopped after the fourth pass")
  Assert.equal(#state.textRequests, 12)
  Assert.equal(run.lookups, 0)
  ns.RecipeTexts.Queue()
  frame()
  Assert.same(delays(), { 1 }, "the next open starts over")
end

-- Only the first pass saves a text: the later ones have nothing new for the lookup.
local function testPassWithoutANewTextAsksForNoLookup()
  local ns, state, db, run = setup()
  state.texts = { [1] = CRUSADER }
  ns.RecipeTexts.Queue()
  for _, delay in ipairs({ 1, 5, 30 }) do
    frame()
    fire(delay)
  end
  frame()
  Assert.same(db.catalog[ENCH].texts, { [1] = CRUSADER })
  Assert.equal(#state.textRequests, 9, "all four passes ran")
  Assert.equal(run.lookups, 1, "only the pass that saved asks")
end

local function testUnfilledTextIsNotSaved()
  local ns, state, db, run = setup()
  state.texts = { [1] = "Increases Strength by $s1.", [2] = "Permanently enchant bracers to give 0 additional armor.", [3] = "" }
  ns.RecipeTexts.Queue()
  frame()
  Assert.same(db.catalog[ENCH].texts, {})
  Assert.equal(run.lookups, 0)
  Assert.same(delays(), { 1 })
end

local function testQueueStartsOver()
  local ns = setup()
  ns.RecipeTexts.Queue()
  frame()
  fire(1)
  frame()
  Assert.same(delays(), { 5 })
  ns.RecipeTexts.Queue()
  Assert.same(delays(), {}, "the old timer is cancelled at once")
  frame()
  Assert.same(delays(), { 1 })
end

-- Each read costs 3 ms of the 2 ms budget, so a frame has room for one recipe.
local function slowTexts()
  local api = rawget(_G, "C_Spell") -- rawget: the language server knows no type for it, so no duplicate field
  local read = api.GetSpellDescription
  function api.GetSpellDescription(id)
    Wow.clock.profile = Wow.clock.profile + 3
    return read(id)
  end
end

local function testQueueInTheMiddleOfAPass()
  local ns, state, db, run = setup()
  state.texts = { [1] = CRUSADER, [2] = STRENGTH, [3] = AGILITY }
  slowTexts()
  ns.RecipeTexts.Queue()
  tick()
  Assert.equal(#state.textRequests, 1, "one recipe per step")
  Assert.equal(run.lookups, 0)
  ns.RecipeTexts.Queue()
  frame()
  Assert.same(db.catalog[ENCH].texts, { [1] = CRUSADER, [2] = STRENGTH, [3] = AGILITY })
  Assert.equal(run.lookups, 1)
end

-- The new pass saves nothing itself: the request for what the cancelled one saved must not be lost.
local function testCancelledPassStillAsksForTheLookup()
  local ns, state, db, run = setup()
  state.texts = { [1] = CRUSADER }
  slowTexts()
  ns.RecipeTexts.Queue()
  tick()
  Assert.same(db.catalog[ENCH].texts, { [1] = CRUSADER })
  ns.RecipeTexts.Queue()
  frame()
  Assert.equal(run.lookups, 1)
end

-- The list goes away between two steps: a loaded text that is refused does not count as saved.
local function testRefusedTextAsksForNoLookup()
  local ns, state, db, run = setup()
  state.texts = { [2] = STRENGTH, [3] = AGILITY }
  slowTexts()
  ns.RecipeTexts.Queue()
  tick()
  db.catalog = {}
  frame()
  Assert.equal(#state.textRequests, 3, "the pass ran to its end")
  Assert.same(db.catalog, {})
  Assert.equal(run.lookups, 0)
end

local function testInstance()
  local ns, state = setup()
  inInstance(true)
  ns.RecipeTexts.Queue()
  frame()
  Assert.same({ state.textRequests, delays() }, { {}, {} })
  inInstance(false)
  ns.RecipeTexts.Queue()
  frame()
  inInstance(true)
  fire(1)
  frame()
  Assert.equal(#state.textRequests, 3, "no second pass")
  Assert.same(delays(), {})
  inInstance(false)
  frame()
  Assert.same(delays(), {}, "leaving does not start it again")

  ns.RecipeTexts.Queue()
  frame()
  Assert.same(delays(), { 1 })
  inInstance(true)
  ns.RecipeTexts.Queue()
  Assert.same(delays(), {}, "a Queue in an instance cancels the pending timer")
  inInstance(false)
end

local function testCombat()
  local ns, state = setup()
  Wow.combat = true
  ns.RecipeTexts.Queue()
  frame()
  Assert.same(state.textRequests, {})
  Wow.combat = false
  Wow.fireEvent("PLAYER_REGEN_ENABLED")
  frame()
  Assert.equal(#state.textRequests, 3)
end

-- With a list left over from an English session.
local function testOffElsewhere()
  for _, opts in ipairs({ { locale = "deDE" }, { flavor = "retail" } }) do
    local ns, state, db = setup(opts)
    db.catalog = { [ENCH] = { build = "0", names = NAMES, texts = {} } }
    ns.RecipeTexts.Queue()
    Assert.equal(ns.Slicer.IsRunning("texts"), false)
    frame()
    Assert.same({ state.textRequests, delays() }, { {}, {} })
  end
end

local function testMissingClientCalls()
  local ns = setup({ noSpellApi = true })
  ns.RecipeTexts.Queue()
  frame()
  Assert.same(delays(), { 1 })

  local state
  ns, state = setup({ noNewTimer = true })
  ns.RecipeTexts.Queue()
  frame()
  Assert.equal(#state.textRequests, 3)
  Assert.same(delays(), {}, "one pass only")
end

return function()
  testTextsArriveLate()
  testStopsAfterTheFourthPass()
  testPassWithoutANewTextAsksForNoLookup()
  testUnfilledTextIsNotSaved()
  testQueueStartsOver()
  testQueueInTheMiddleOfAPass()
  testCancelledPassStillAsksForTheLookup()
  testRefusedTextAsksForNoLookup()
  testInstance()
  testCombat()
  testOffElsewhere()
  testMissingClientCalls()
  Wow.reset()
end
