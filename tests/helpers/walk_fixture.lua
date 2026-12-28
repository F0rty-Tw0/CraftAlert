-- The walk of the Enchanting window over the real ModernReader, ReadJob, RecipeCatalog and lookup job
-- (spec cannot-make §5.2, §6.1), for the test_catalog_walk and test_incomplete_walk tests.
--   local ns, state, db, calls = Walk.setup()   -- state: tests/helpers/professions_retail
--   Walk.walk(ns)                               -- opens the window and runs every job to its end
--   Walk.slowReads(); Walk.open(); Walk.tick()  -- reads one recipe
--   Walk.me(db)                                 -- the character's record; Walk.char is its key
local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")
local CatalogFixture = require("tests.helpers.catalog_fixture")
local ProfessionsRetail = require("tests.helpers.professions_retail")

local BS, ENCH = 164, 333
local Walk = {
  BS = BS,
  ENCH = ENCH,
  COOKING = 185,
  OWN_ENCH = { professionID = 2909, parentProfessionID = ENCH }, -- a loaded answer with its expansion line
  OWN_BS = { professionID = 2872, parentProfessionID = BS },
  UNLOADED = { professionID = 0 },
  REQUEST = "LF enchanter crusader",
  BRACER = "Enchant Bracer - Health",
  CRUSADER = "Enchant Weapon - Crusader",
  STATS = "Enchant Chest - Stats",
  char = "Me", -- setup changes it to "Me-Realm" on Retail
}

function Walk.me(db)
  return db.characters[Walk.char]
end

function Walk.enchant(id, name, learned, profession)
  return { id = id, name = name, learned = learned, profession = profession or Walk.OWN_ENCH }
end

function Walk.prof(db, key)
  return Walk.me(db).professions[key]
end

function Walk.clear(list)
  for i = #list, 1, -1 do
    list[i] = nil
  end
  return list
end

-- Records `label` (or what it makes of the arguments) in calls, then calls on.
local function record(calls, module, name, label)
  local original = module[name]
  module[name] = function(...)
    calls[#calls + 1] = type(label) == "function" and label(...) or label
    return original(...)
  end
end

local function recordAll(ns, calls)
  record(calls, ns.RecipeCatalog, "Save", "save")
  record(calls, ns.RecipeCatalog, "Settle", "settle")
  record(calls, ns.RecipeTexts, "Queue", "texts")
  record(calls, ns.CannotMakeLookup, "Request", "lookup")
  record(calls, ns.Index, "RequestRebuild", function(reason)
    return "rebuild:" .. reason
  end)
end

local function stubPlayer()
  Wow.stub("UnitName", function()
    return "Me"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return "Realm"
  end)
end

-- "Me" with Blacksmithing and Enchanting and the Enchanting window. Recipe 1 is stored as the walk
-- would store it, so a walk changes nothing. opts: { flavor, locale, unread }, Forever in English
-- unless they say otherwise. `calls` gets the effects of a finished walk in order. state.onFinished
-- runs at the very end of a walk, before any job it asked for.
function Walk.setup(opts)
  opts = opts or {}
  local ns = Fixture.load(opts.flavor or "forever")
  stubPlayer()
  local state = ProfessionsRetail.install({
    slots = { { name = "Blacksmithing", skillLine = BS }, { name = "Enchanting", skillLine = ENCH } },
    base = ENCH,
    texts = {},
    recipes = { Walk.enchant(1, Walk.BRACER, true), Walk.enchant(2, Walk.CRUSADER, false) },
  })
  Wow.newTimers()
  ns.PlayerName.Init()
  Walk.char = ns.PlayerName.Own()
  local db = ns.Defaults.Db()
  ns.ProfessionList = Fresh.require("Professions.ProfessionList")
  ns.ProfessionList.Refresh(db, Walk.char)
  Walk.me(db).recipes[1] = { name = Walk.BRACER, prof = ENCH, line = 2909 }
  Walk.prof(db, ENCH).read, Walk.prof(db, ENCH).newestLine = not opts.unread, 2909
  ns.Index.Configure(db, {})
  ns.Index.OnRebuilt(ns.Matcher.SetIndex) -- before the lookup subscribes, as in Bootstrap
  CatalogFixture.load(ns, db, opts.locale)
  Fresh.require("Professions.BindLookup")
  Fresh.require("Professions.RecipeStore")
  Fresh.require("Professions.ReadJob")
  Fresh.require("Professions.QualityReach").Queue = function()
    if state.onFinished then
      state.onFinished()
    end
  end
  ns.ModernReader = Fresh.require("Professions.ModernReader")
  ns.ModernReader.Install(db)
  local calls = {}
  recordAll(ns, calls)
  ns.Index.Rebuild()
  ns.Slicer.Drain()
  return ns, state, db, Walk.clear(calls)
end

function Walk.open()
  Wow.fireEvent("TRADE_SKILL_SHOW")
end

function Walk.close()
  Wow.fireEvent("TRADE_SKILL_CLOSE")
end

function Walk.walk(ns)
  Walk.open()
  ns.Slicer.Drain()
end

function Walk.reopen(ns)
  Walk.close()
  Walk.walk(ns)
end

function Walk.listUpdate(ns)
  Wow.fireEvent("TRADE_SKILL_LIST_UPDATE")
  Wow.runFrames()
  ns.Slicer.Drain()
end

-- One frame of the Slicer.
function Walk.tick()
  Assert.equal(Wow.runTimer(0), true, "a frame is queued")
end

-- Each read costs more than the budget of a frame, so one tick reads one recipe.
function Walk.slowReads()
  local api = _G["C_TradeSkillUI"]
  local original = api.GetRecipeInfo
  rawset(api, "GetRecipeInfo", function(id)
    Wow.clock.profile = Wow.clock.profile + 3
    return original(id)
  end)
end

return Walk
