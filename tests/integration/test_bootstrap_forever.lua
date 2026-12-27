-- The whole addon on Forever, loaded from the TOC and started only by ADDON_LOADED and
-- PLAYER_LOGIN: one character stays one record whether the client names a realm or not.
local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Widgets = require("tests.helpers.widgets")
local SettingsFixture = require("tests.helpers.settings_fixture")
local Toc = require("tests.helpers.toc")
local ProfessionsRetail = require("tests.helpers.professions_retail")

local BS = 164
local OWN, ALT, REALM = "First Last", "Alt Name", "OldRealm"
local ITEMS = { [190001] = { "INVTYPE_WAIST", 4, 4 }, [190004] = { "INVTYPE_HEAD", 4, 4 } }

local function nothing() end

-- One session with `db` saved and the client naming `realm` (nil: none). → ns, the errors reported.
local function login(db, realm)
  Wow.reset()
  Wow.flavor("forever")
  Wow.clock.time = 100000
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
  ProfessionsRetail.install({ slots = { { name = "Blacksmithing", skillLine = BS } }, base = BS, recipes = {}, items = ITEMS, autoCache = true })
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

return function()
  testTwinsBecomeOne()
  testAltToggle()
  Wow.reset()
end
