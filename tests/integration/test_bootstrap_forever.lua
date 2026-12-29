-- The whole addon on Forever, loaded from the TOC and started only by ADDON_LOADED and
-- PLAYER_LOGIN: one character stays one record whether the client names a realm or not, and a request
-- for a recipe nobody here can make stops being an alert (spec cannot-make).
local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Widgets = require("tests.helpers.widgets")
local SettingsFixture = require("tests.helpers.settings_fixture")
local Toc = require("tests.helpers.toc")
local ProfessionsRetail = require("tests.helpers.professions_retail")

local BS, ENCH = 164, 333
local OWN, ALT, REALM = "First Last", "Alt Name", "OldRealm"
local NOW = 100000
local ITEMS = { [190001] = { "INVTYPE_WAIST", 4, 4 }, [190004] = { "INVTYPE_HEAD", 4, 4 } }

local BLACKSMITHING = { slots = { { name = "Blacksmithing", skillLine = BS } }, base = BS, recipes = {} }

local function nothing() end

-- The client's language and build number, and the timers the enchant texts wait on: each only when
-- `opts` names it, so a session without them is a client with no language and build "0".
local function stubClient(opts)
  if opts.locale then
    Wow.stub("GetLocale", function()
      return opts.locale
    end)
  end
  if opts.build then
    local version, _, date, toc = _G["GetBuildInfo"]()
    Wow.stub("GetBuildInfo", function()
      return version, opts.build, date, toc
    end)
  end
  if opts.texts then
    Wow.newTimers()
  end
end

-- One session with `db` saved and the client naming `realm` (nil: none). `opts` (default: Blacksmithing
-- with an empty window) = { locale, build, slots, base, recipes, texts }: see stubClient, and
-- ProfessionsRetail for the rest. → ns, the errors reported.
local function login(db, realm, opts)
  opts = opts or BLACKSMITHING
  Wow.reset()
  Wow.flavor("forever")
  Wow.clock.time = NOW
  Wow.stub("C_ChatInfo", { SendAddonMessage = nothing, SendChatMessage = nothing })
  Wow.stub("ChatFrameUtil", { SendTellWithMessage = nothing, SendTell = nothing })
  Wow.stub("C_FriendList", { SendWho = nothing, SetWhoToUi = nothing })
  Wow.stub("SlashCmdList", {})
  Wow.stub("UISpecialFrames", {})
  Wow.stub("IsResting", function()
    return true
  end)
  Wow.stub("UnitIsAFK", function()
    return false
  end)
  Wow.stub("UnitName", function()
    return "First", "Last"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return realm
  end)
  Wow.stub("GetRealmName", function()
    return realm or ""
  end)
  Wow.stub("CraftAlertDB", db)
  stubClient(opts)
  ProfessionsRetail.install({
    slots = opts.slots,
    base = opts.base,
    recipes = opts.recipes,
    texts = opts.texts,
    items = ITEMS,
    autoCache = true,
  })
  rawset(_G["C_TradeSkillUI"], "GetCraftingOperationInfo", nothing)
  Wow.stub("Enum", { TradeskillSlotDataType = { ModifiedReagent = 1 }, CraftingReagentType = { Finishing = 3 } })
  Wow.stub("C_CurrencyInfo", { GetCurrencyInfo = nothing })
  local ns, errors = {}, {}
  for _, path in ipairs(Toc.luaFiles()) do
    assert(loadfile(path))("CraftAlert", ns)
  end
  ns.EventRouter.ReportError = function(err)
    errors[#errors + 1] = err
  end
  Wow.fireEvent("ADDON_LOADED", "CraftAlert")
  Wow.fireEvent("PLAYER_LOGIN")
  ns.Index.Rebuild()
  return ns, errors
end

local function character(fields)
  local record = {
    source = "local",
    enabled = true,
    realms = {},
    professions = { [BS] = { name = "Blacksmithing", primary = false, read = true } },
    recipes = {},
  }
  for key, value in pairs(fields) do
    record[key] = value
  end
  return record
end

local function belt(muted)
  return { name = "Sim Plate Belt", prof = BS, item = 190001, bind = 2, muted = muted }
end

local function helm()
  return { name = "Sim Plate Helm", prof = BS, item = 190004, bind = 2 }
end

local function request(text)
  Wow.fireEvent("CHAT_MSG_CHANNEL", text, "Some Buyer", "", "2. Trade", "Some Buyer", "", 2, 2, "Trade - English", 0, 1, nil)
end

local function keys(map)
  local list = {}
  for key in pairs(map) do
    list[#list + 1] = key
  end
  table.sort(list)
  return list
end

-- The belt was muted and the main crafter picked while the client named a realm; since it stopped,
-- the player's recipes were read again under the bare name.
local function testTwinsBecomeOne()
  local older = character({
    recipes = { [9001] = belt(true) },
    professions = { [BS] = { name = "Blacksmithing", primary = true, read = true } },
  })
  local db = { schema = 1, characters = { [OWN .. "-" .. REALM] = older, [OWN] = character({ recipes = { [9001] = belt(), [9004] = helm() } }) } }
  for session, realm in ipairs({ false, REALM, false }) do
    local ns, errors = login(db, realm or nil)
    Assert.same(errors, {}, "session " .. session)
    Assert.same(keys(db.characters), { OWN }, "session " .. session)
    local record = db.characters[OWN]
    Assert.equal(record.recipes[9001].muted, true)
    Assert.equal(record.professions[BS].primary, true)
    request("LF plate belt")
    Assert.equal(ns.Leads.Latest(), nil, "the muted recipe makes no lead")
    request("LF plate helm")
    local lead = assert(ns.Leads.Latest(), "the other one does")
    Assert.equal(lead.crafter, OWN)
    Assert.equal(lead.customer, "Some Buyer")
    Assert.falsy(ns.Greeting.Build(lead, db.settings):find("My alt", 1, true), "the player is not their own alt")
    db.leads = {}
  end
end

-- An alt stored under its realm key: the Crafters page shows it listening, and off means off.
local function testAltToggle()
  local db = {
    schema = 1,
    characters = { [ALT .. "-" .. REALM] = character({ recipes = { [9001] = belt() } }), [OWN] = character({ recipes = { [9004] = helm() } }) },
  }
  local ns = login(db, nil)
  Assert.equal(ns.Index.Current().size, 2)
  SettingsFixture.open(ns, "Crafters")
  Widgets.pick(SettingsFixture.row("Character").input, ALT)
  local toggle = SettingsFixture.row("Listen for this character").input
  Assert.equal(toggle:GetChecked(), true)
  Widgets.click(toggle)
  Assert.equal(db.characters[ALT].enabled, false)
  ns.Index.Rebuild()
  Assert.equal(ns.Index.Current().size, 1, "the alt left the index")
end

local OWN_ENCH = { professionID = 2909, parentProfessionID = ENCH }
local HEALTH, CRUSADER = 1, 2 -- recipe IDs: the enchant the player knows, and the one asked for
local REQUEST = "LF enchanter crusader"

-- A client in `locale` on game build `build`, whose Enchanting window lists both enchants.
local function enchanting(locale, build)
  return {
    locale = locale,
    build = build,
    slots = { { name = "Enchanting", skillLine = ENCH } },
    base = ENCH,
    recipes = {
      { id = HEALTH, name = "Enchant Bracer - Health", learned = true, profession = OWN_ENCH },
      { id = CRUSADER, name = "Enchant Weapon - Crusader", learned = false, profession = OWN_ENCH },
    },
    texts = {},
  }
end

local function enchanterDb()
  return {
    schema = 1,
    characters = {
      [OWN] = character({
        professions = { [ENCH] = { name = "Enchanting", primary = true, read = true } },
        recipes = { [HEALTH] = { name = "Enchant Bracer - Health", prof = ENCH } },
      }),
    },
  }
end

-- Whether REQUEST made a lead in a fresh session with `db`. `act()` runs before the request. → bool, ns.
local function alerts(db, opts, act)
  db.leads = {}
  local ns, errors = login(db, nil, opts)
  ns.Slicer.Drain()
  if act then
    act()
    ns.Slicer.Drain()
  end
  request(REQUEST)
  Assert.same(errors, {})
  return ns.Leads.Latest() ~= nil, ns
end

local function openWindow()
  Wow.fireEvent("TRADE_SKILL_SHOW")
end

local function learnSecretly()
  Wow.fireEvent("NEW_RECIPE_LEARNED", Wow.secret(CRUSADER))
end

-- Silence needs the check on (English), a list of the running game build and no doubt. Every session
-- is a /reload with the same saved data.
local function testCannotMake()
  local db = enchanterDb()
  Assert.equal(alerts(db, enchanting("enUS", "100")), true, "no list yet")
  Assert.equal(alerts(db, enchanting("deDE", "100"), openWindow), true, "another language")
  Assert.equal(db.catalog, nil, "and nothing is saved in it")
  Assert.equal(alerts(db, enchanting("enUS", "100")), true, "back in English: still no list")
  Assert.equal(alerts(db, enchanting("enUS", "100"), openWindow), false, "silent after one open")
  Assert.equal(db.catalog[ENCH].names[CRUSADER], "Enchant Weapon - Crusader")
  Assert.equal(alerts(db, enchanting("enGB", "100")), false, "from the saved list, without opening the window")

  local alerted, german = alerts(db, enchanting("deDE", "100"))
  Assert.equal(alerted, true, "the saved list is not used in another language")
  Assert.equal(german.Index.Current().cannot, nil)
  Assert.equal(alerts(db, enchanting("enUS", "100")), false, "back in English, same build")

  Assert.equal(alerts(db, enchanting("enUS", "101")), true, "a new game build")
  Assert.equal(alerts(db, enchanting("enUS", "101"), openWindow), false, "until the window is opened again")

  -- Learned while the client is German: the mark is there when it is English again.
  Assert.equal(alerts(db, enchanting("deDE", "101"), learnSecretly), true)
  Assert.equal(db.characters[OWN].professions[ENCH].unsure, true)
  Assert.equal(alerts(db, enchanting("enUS", "101")), true, "in doubt")
  Assert.equal(alerts(db, enchanting("enUS", "101"), openWindow), false, "the walk ends the doubt")
end

-- Spec cannot-make §8, Loading to Ready: a request by amount alerts until the text pass brought the text
-- that gives it. Then "Off" and a new game build from Ready.
local function testTextsArrive()
  local spellPower = 3
  local db = enchanterDb()
  local function client(locale, build)
    local opts = enchanting(locale, build)
    opts.recipes[3] = { id = spellPower, name = "Enchant Weapon - Spell Power", learned = false, profession = OWN_ENCH }
    opts.texts[HEALTH] = "Permanently enchant bracers to increase the health of the wearer by 5."
    return opts
  end
  local function amountAlerts(ns)
    db.leads = {}
    ns.Leads.Restore(db)
    request("LF enchanter 30 sp")
    return ns.Leads.Latest() ~= nil
  end
  local opts = client("enUS", "100")
  local alerted, ns = alerts(db, opts, openWindow)
  Assert.equal(alerted, false, "by name: silent while texts are missing")
  Assert.equal(amountAlerts(ns), true, "the text of Spell Power is missing")

  opts.texts[CRUSADER] = "Permanently enchant a melee weapon to often increase Strength by 100 for 15 sec."
  opts.texts[spellPower] = "Permanently enchant a Melee Weapon to add up to 30 damage to spells."
  Assert.equal(Wow.runTimer(1), true, "the second pass waits")
  ns.Slicer.Drain()
  Assert.same(ns.RecipeCatalog.MissingTexts(), {})
  Assert.equal(amountAlerts(ns), false, "ready")

  for _, case in ipairs({ { "deDE", "100", true }, { "enUS", "100", false }, { "enUS", "101", true } }) do
    local locale, build, expected = unpack(case)
    alerted, ns = alerts(db, client(locale, build))
    Assert.same({ alerted, amountAlerts(ns) }, { expected, expected }, locale .. ", build " .. build)
  end
end

-- A list of both enchants, saved by a walk of build 100 with these texts.
local function savedList(texts)
  local db, opts = enchanterDb(), enchanting("enUS", "100")
  opts.texts = texts
  alerts(db, opts, openWindow)
  return db.catalog
end

-- What the first login on a character that was an import finds. aged: the import is over 7 days old, so
-- the profession was in doubt before; german: that login is on a German client, and an English one follows.
local function importStates()
  local texts = { [HEALTH] = "Increases the health of the wearer by 5.", [CRUSADER] = "Often increases Strength by 100." }
  return {
    { what = "no list" },
    { what = "doubtful", catalog = savedList({}), aged = true },
    { what = "loading", catalog = savedList({}) },
    { what = "ready", catalog = savedList(texts) },
    { what = "off, loading", catalog = savedList({}), german = true },
    { what = "off, ready", catalog = savedList(texts), german = true },
  }
end

-- → { what, whether the profession is in doubt, the local record under its older key }
---@return { [1]: string, [2]: boolean, [3]: table|nil }[]
local function twinsOfTheImport()
  local function enchanter(read)
    return character({ professions = { [ENCH] = { name = "Enchanting", primary = true, read = read } } })
  end
  return {
    { "the import alone", true },
    { "a local record without the profession", true, character({}) },
    { "a local record that never read it", true, enchanter(false) },
    { "a local record that had read it", false, enchanter(true) },
  }
end

-- Spec cannot-make §5.2 case 2: the player logs in on a character that was an import, with or without a
-- second record of it that was local. Nothing but the mark can tell that the list may be old.
local function testPlayedImportAlerts()
  for _, state in ipairs(importStates()) do
    for _, case in ipairs(twinsOfTheImport()) do
      local label, isDoubt = state.what .. ", " .. case[1], case[2]
      local db = enchanterDb()
      local own = db.characters[OWN]
      db.catalog = state.catalog
      own.source, own.importedAt = "import", state.aged and NOW - 604801 or NOW
      db.characters[OWN .. "-" .. REALM] = case[3]
      if state.german then
        Assert.equal(alerts(db, enchanting("deDE", "100")), true, label .. ", in German")
      end
      Assert.equal(alerts(db, enchanting("enUS", "100")), isDoubt or state.catalog == nil, label)
      Assert.same(keys(db.characters), { OWN }, label)
      Assert.equal(db.characters[OWN].professions[ENCH].unsure, isDoubt or nil, label)
      Assert.equal(alerts(db, enchanting("enUS", "100"), openWindow), false, label .. ", after a walk")
    end
  end
end

-- A rebuilt index starts without a lookup, so its lines alert until the job has brought one.
local function testEveryRebuildGetsItsLookup()
  local db = enchanterDb()
  local _, ns = alerts(db, enchanting("enUS", "100"), openWindow)
  Assert.truthy(ns.Index.Current().cannot)
  ns.Index.Rebuild()
  Assert.equal(ns.Index.Current().cannot, nil)
  ns.Slicer.Drain()
  Assert.truthy(ns.Index.Current().cannot, "the rebuild started the job")
end

return function()
  testTwinsBecomeOne()
  testAltToggle()
  testCannotMake()
  testTextsArrive()
  testPlayedImportAlerts()
  testEveryRebuildGetsItsLookup()
  Wow.reset()
end
