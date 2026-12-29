local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")

local function load(flavorKey)
  Wow.reset()
  Wow.flavor(flavorKey)
  return Fresh.require("Core.FlavorCompat")
end

local function testFlavorKeys()
  local expected = {
    retail = { isRetail = true, isForever = false, isClassic = false },
    forever = { isRetail = false, isForever = true, isClassic = false },
    era = { isRetail = false, isForever = false, isClassic = true },
    tbc = { isRetail = false, isForever = false, isClassic = true },
    wrath = { isRetail = false, isForever = false, isClassic = true },
    cata = { isRetail = false, isForever = false, isClassic = true },
    mop = { isRetail = false, isForever = false, isClassic = true },
  }
  for key, flags in pairs(expected) do
    local FlavorCompat = load(key)
    Assert.equal(FlavorCompat.flavorKey, key)
    Assert.equal(FlavorCompat.isRetail, flags.isRetail, key .. ".isRetail")
    Assert.equal(FlavorCompat.isForever, flags.isForever, key .. ".isForever")
    Assert.equal(FlavorCompat.isClassic, flags.isClassic, key .. ".isClassic")
  end
end

local function testForeverSignals()
  -- WOW_PROJECT_CAMELOT == WOW_PROJECT_ID alone is enough.
  Wow.reset()
  Wow.stub("WOW_PROJECT_MAINLINE", 1)
  Wow.stub("WOW_PROJECT_CAMELOT", 18)
  Wow.stub("WOW_PROJECT_ID", 18)
  Wow.stub("GetBuildInfo", nil)
  local byProject = Fresh.require("Core.FlavorCompat")
  Assert.truthy(byProject.isForever)
  Assert.equal(byProject.flavorKey, "forever")

  -- TOC 16001 on the retail engine id, no CAMELOT constant: the fallback.
  Wow.reset()
  Wow.flavor("retail")
  Wow.stub("GetBuildInfo", function()
    return "1.60.1", "70450", "Oct 1 2026", 16001
  end)
  local byToc = Fresh.require("Core.FlavorCompat")
  Assert.truthy(byToc.isForever)
  Assert.falsy(byToc.isRetail)
  Assert.equal(byToc.flavorKey, "forever")

  -- A CAMELOT constant that differs from the running project is not Forever.
  Wow.reset()
  Wow.flavor("era")
  Wow.stub("WOW_PROJECT_CAMELOT", 18)
  Assert.falsy(Fresh.require("Core.FlavorCompat").isForever)
end

local function testNoBuildInfoDefaultsToRetail()
  Wow.reset()
  Wow.stub("WOW_PROJECT_ID", nil)
  Wow.stub("GetBuildInfo", nil)
  local FlavorCompat = Fresh.require("Core.FlavorCompat")
  Assert.truthy(FlavorCompat.isRetail)
  Assert.equal(FlavorCompat.flavorKey, "retail")
end

-- The build as saved in CraftAlertDB.catalog; read per call.
local function testGameBuild()
  local FlavorCompat = load("forever")
  Wow.stub("GetBuildInfo", function()
    return "1.60.1", "70450", "Oct 1 2026", 16001
  end)
  Assert.equal(FlavorCompat.GameBuild(), "70450")
  Wow.stub("GetBuildInfo", function()
    return "1.60.1", 70450, "Oct 1 2026", 16001
  end)
  Assert.equal(FlavorCompat.GameBuild(), "70450", "always a string")
  Wow.stub("GetBuildInfo", nil)
  Assert.equal(FlavorCompat.GameBuild(), nil)
end

local function testHasCraftFrame()
  local function craftFrame(key, apiPresent)
    Wow.reset()
    Wow.flavor(key)
    Wow.stub("GetCraftDisplaySkillLine", apiPresent and function() end or nil)
    return Fresh.require("Core.FlavorCompat").hasCraftFrame
  end
  Assert.equal(craftFrame("tbc", true), true)
  Assert.equal(craftFrame("era", true), true)
  Assert.equal(craftFrame("tbc", false), false)
  Assert.equal(craftFrame("wrath", true), false)
  Assert.equal(craftFrame("retail", true), false)
end

local function testWrappersPreferNamespacedApis()
  local FlavorCompat = load("retail")
  local calls = {}
  Wow.stub("SendChatMessage", function()
    calls[#calls + 1] = "global"
  end)
  Wow.stub("C_ChatInfo", {
    SendChatMessage = function(msg, chatType, lang, target)
      calls[#calls + 1] = table.concat({ msg, chatType, lang, target }, "|")
    end,
  })
  FlavorCompat.SendChatMessage("hi", "WHISPER", "Common", "Bob")
  Assert.same(calls, { "hi|WHISPER|Common|Bob" })

  Wow.stub("C_ChatInfo", nil)
  FlavorCompat.SendChatMessage("hi", "WHISPER", "Common", "Bob")
  Assert.equal(calls[2], "global")

  Wow.stub("C_Item", {
    GetItemInfoInstant = function(id)
      return id, "namespaced"
    end,
  })
  Wow.stub("GetItemInfoInstant", function(id)
    return id, "global"
  end)
  Assert.equal(select(2, FlavorCompat.GetItemInfoInstant(7)), "namespaced")
  Wow.stub("C_Item", nil)
  Assert.equal(select(2, FlavorCompat.GetItemInfoInstant(7)), "global")
  Assert.equal(FlavorCompat.GetItemInfo(7), nil)

  Wow.stub("C_Spell", {
    GetSpellTexture = function(id)
      return "namespaced-" .. id
    end,
  })
  Wow.stub("GetSpellTexture", function(id)
    return "global-" .. id
  end)
  Assert.equal(FlavorCompat.GetSpellTexture(9), "namespaced-9")
  Wow.stub("C_Spell", nil)
  Assert.equal(FlavorCompat.GetSpellTexture(9), "global-9")
  Wow.stub("GetSpellTexture", nil)
  Assert.equal(FlavorCompat.GetSpellTexture(9), nil)

  local requested = {}
  Wow.stub("C_Spell", {
    RequestLoadSpellData = function(id)
      requested[#requested + 1] = id
    end,
    GetSpellDescription = function(id)
      return "text-" .. id
    end,
  })
  FlavorCompat.RequestLoadSpellData(9)
  Assert.same(requested, { 9 })
  Assert.equal(FlavorCompat.GetSpellDescription(9), "text-9")
  Wow.stub("C_Spell", nil)
  Assert.equal(FlavorCompat.RequestLoadSpellData(9), nil)
  Assert.equal(FlavorCompat.GetSpellDescription(9), nil)

  Wow.stub("C_AutoComplete", {
    GetAutoCompleteRealms = function()
      return { "OwnRealm" }
    end,
  })
  Assert.same(FlavorCompat.GetAutoCompleteRealms(), { "OwnRealm" })
  Wow.stub("C_AutoComplete", nil)
  Assert.equal(FlavorCompat.GetAutoCompleteRealms(), nil)
end

-- /ca perf reads the addon's memory in KB: the usage is refreshed first (the client caches it),
-- through C_AddOns when it has the functions, else the globals; nil when neither exists.
local function testAddOnMemoryUsage()
  local FlavorCompat = load("retail")
  local calls = {}
  local function api(source, usage)
    return {
      UpdateAddOnMemoryUsage = function()
        calls[#calls + 1] = source .. ":update"
      end,
      GetAddOnMemoryUsage = function(name)
        calls[#calls + 1] = source .. ":get:" .. name
        return usage
      end,
    }
  end
  local globals = api("global", 12.5)
  Wow.stub("UpdateAddOnMemoryUsage", globals.UpdateAddOnMemoryUsage)
  Wow.stub("GetAddOnMemoryUsage", globals.GetAddOnMemoryUsage)
  Assert.equal(FlavorCompat.GetAddOnMemoryUsage("CraftAlert"), 12.5)
  Assert.same(calls, { "global:update", "global:get:CraftAlert" })

  calls = {}
  Wow.stub("C_AddOns", api("namespace", 34))
  Assert.equal(FlavorCompat.GetAddOnMemoryUsage("CraftAlert"), 34)
  Assert.same(calls, { "namespace:update", "namespace:get:CraftAlert" })

  Wow.stub("C_AddOns", nil)
  Wow.stub("UpdateAddOnMemoryUsage", nil)
  Wow.stub("GetAddOnMemoryUsage", nil)
  Assert.equal(FlavorCompat.GetAddOnMemoryUsage("CraftAlert"), nil)
end

local function testIsAddOnLoaded()
  local FlavorCompat = load("retail")
  Wow.stub("C_AddOns", {
    IsAddOnLoaded = function()
      return true, true
    end,
  })
  Assert.equal(FlavorCompat.IsAddOnLoaded("Blizzard_Professions"), true, "namespace loaded")

  Wow.stub("C_AddOns", {
    IsAddOnLoaded = function()
      return false
    end,
  })
  Wow.stub("IsAddOnLoaded", function()
    return 1
  end)
  Assert.equal(FlavorCompat.IsAddOnLoaded("Blizzard_Professions"), false, "namespace wins over global")

  Wow.stub("C_AddOns", nil)
  Assert.equal(FlavorCompat.IsAddOnLoaded("Blizzard_Professions"), true, "global 1 is true")

  Wow.stub("IsAddOnLoaded", nil)
  Assert.equal(FlavorCompat.IsAddOnLoaded("Blizzard_Professions"), false, "no api")
end

local function testTellWrappers()
  local FlavorCompat = load("retail")
  local sent = {}
  Wow.stub("ChatFrameUtil", {
    SendTellWithMessage = function(name, msg)
      sent[#sent + 1] = name .. ":" .. msg
    end,
    SendTell = function(name)
      sent[#sent + 1] = name
    end,
  })
  Assert.truthy(FlavorCompat.SendTellWithMessage("Bob-Realm", "hello"))
  Assert.truthy(FlavorCompat.SendTell("Bob-Realm"))
  Assert.same(sent, { "Bob-Realm:hello", "Bob-Realm" })

  Wow.stub("ChatFrameUtil", nil)
  Assert.falsy(FlavorCompat.SendTellWithMessage("Bob-Realm", "hello"))
  Assert.falsy(FlavorCompat.SendTell("Bob-Realm"))
end

local function testIsSecretValue()
  Wow.reset()
  Wow.stub("issecretvalue", nil)
  local without = Fresh.require("Core.FlavorCompat")
  Assert.equal(without.issecretvalue("anything"), false)

  Wow.reset()
  local FlavorCompat = Fresh.require("Core.FlavorCompat")
  Assert.equal(FlavorCompat.issecretvalue(Wow.secret("hidden")), true)
  Assert.equal(FlavorCompat.issecretvalue("plain"), false)
end

-- The chat-GUID class guard: the API is read per call, and a secret, missing or raising answer is nil.
local function testClassOf()
  local FlavorCompat = load("retail")
  local calls = 0
  local reply = function()
    return "Warrior", "WARRIOR"
  end
  Wow.stub("GetPlayerInfoByGUID", function()
    calls = calls + 1
    return reply()
  end)
  Assert.equal(FlavorCompat.ClassOf("Player-1-0A"), "WARRIOR", "stubbed after load: read per call")
  Assert.equal(calls, 1)
  Assert.equal(FlavorCompat.ClassOf(Wow.secret("Player-1-0B")), nil, "secret GUID")
  -- In game a secret GUID is still a string, so only the secret test can stop it.
  local realSecret = FlavorCompat.issecretvalue
  FlavorCompat.issecretvalue = function(value)
    return value == "Player-1-0S" or realSecret(value)
  end
  Assert.equal(FlavorCompat.ClassOf("Player-1-0S"), nil, "secret GUID that is a string")
  FlavorCompat.issecretvalue = realSecret
  Assert.equal(FlavorCompat.ClassOf(nil), nil, "no GUID")
  Assert.equal(FlavorCompat.ClassOf(42), nil, "not a string")
  Assert.equal(calls, 1, "none of the three reached the API")
  reply = function()
    error("boom")
  end
  Assert.equal(FlavorCompat.ClassOf("Player-1-0C"), nil, "API raises")
  reply = function()
    return "Warrior", nil
  end
  Assert.equal(FlavorCompat.ClassOf("Player-1-0D"), nil, "no class token")
  reply = function()
    return "Warrior", Wow.secret("WARRIOR")
  end
  Assert.equal(FlavorCompat.ClassOf("Player-1-0E"), nil, "secret class token")
  Wow.stub("GetPlayerInfoByGUID", nil)
  Assert.equal(FlavorCompat.ClassOf("Player-1-0F"), nil, "API missing")
end

-- A test GUID takes its class from the session-only map and never reaches the API.
local function testTestClasses()
  local FlavorCompat = load("retail")
  local calls = 0
  Wow.stub("GetPlayerInfoByGUID", function()
    calls = calls + 1
    error("must not be called for a test GUID")
  end)
  FlavorCompat.SetTestClass("Player-0-CRAFTALERTTEST1", "DRUID")
  Assert.equal(FlavorCompat.ClassOf("Player-0-CRAFTALERTTEST1"), "DRUID", "mapped test GUID")
  Assert.equal(FlavorCompat.ClassOf("Player-0-CRAFTALERTTEST2"), nil, "test GUID with no class")
  FlavorCompat.SetTestClass("Player-0-CRAFTALERTTEST1", nil)
  Assert.equal(FlavorCompat.ClassOf("Player-0-CRAFTALERTTEST1"), nil, "nil token clears the entry")
  Assert.equal(calls, 0, "API never reached for a test GUID")
  Wow.stub("GetPlayerInfoByGUID", function()
    return "Warrior", "WARRIOR"
  end)
  Assert.equal(FlavorCompat.ClassOf("Player-1-0A"), "WARRIOR", "real GUID still uses the API")
  FlavorCompat.SetTestClass("Player-0-CRAFTALERTTEST3", "MAGE")
  Assert.equal(FlavorCompat.ClassOf(Wow.secret("Player-0-CRAFTALERTTEST3")), nil, "secret GUID first")
end

-- Only a string GUID that starts with the test prefix is a test GUID.
local function testIsTestGuid()
  local FlavorCompat = load("retail")
  Assert.equal(FlavorCompat.TEST_GUID_PREFIX, "Player-0-CRAFTALERTTEST")
  Assert.equal(FlavorCompat.IsTestGuid("Player-0-CRAFTALERTTEST1"), true, "prefix GUID")
  Assert.equal(FlavorCompat.IsTestGuid(FlavorCompat.TEST_GUID_PREFIX), true, "the bare prefix")
  Assert.equal(FlavorCompat.IsTestGuid("Player-1-0A"), false, "real GUID")
  Assert.equal(FlavorCompat.IsTestGuid("xPlayer-0-CRAFTALERTTEST1"), false, "prefix not at the start")
  Assert.equal(FlavorCompat.IsTestGuid(nil), false, "no GUID")
  Assert.equal(FlavorCompat.IsTestGuid(42), false, "not a string")
end

-- The player's own class guard: the API is read per call; a missing API, a secret or a non-string token is nil.
local function testOwnClass()
  local FlavorCompat = load("retail")
  Assert.equal(FlavorCompat.OwnClass(), nil, "no UnitClass")
  Wow.stub("UnitClass", function()
    return "Mage", "MAGE"
  end)
  Assert.equal(FlavorCompat.OwnClass(), "MAGE", "stubbed after load: read per call")
  -- In game a secret token is still a string, so only the secret test can stop it.
  local realSecret = FlavorCompat.issecretvalue
  FlavorCompat.issecretvalue = function(value)
    return value == "MAGE" or realSecret(value)
  end
  Assert.equal(FlavorCompat.OwnClass(), nil, "secret token that is a string")
  FlavorCompat.issecretvalue = realSecret
  Wow.stub("UnitClass", function()
    return "Mage", 7
  end)
  Assert.equal(FlavorCompat.OwnClass(), nil, "non-string token")
end

-- The player's AFK flag: the API is read per call; a missing API, a secret or a non-boolean is nil.
local function testIsAfk()
  local FlavorCompat = load("retail")
  Assert.equal(FlavorCompat.IsAfk(), nil, "no UnitIsAFK")
  local afk = true
  Wow.stub("UnitIsAFK", function(unit)
    Assert.equal(unit, "player")
    return afk
  end)
  Assert.equal(FlavorCompat.IsAfk(), true, "stubbed after load: read per call")
  afk = false
  Assert.equal(FlavorCompat.IsAfk(), false)
  local realSecret = FlavorCompat.issecretvalue
  FlavorCompat.issecretvalue = function(value)
    return value == false or realSecret(value)
  end
  Assert.equal(FlavorCompat.IsAfk(), nil, "secret flag that is a boolean")
  FlavorCompat.issecretvalue = realSecret
  Wow.stub("UnitIsAFK", function()
    return 1
  end)
  Assert.equal(FlavorCompat.IsAfk(), nil, "non-boolean")
end

-- The instance test: the API is read per call; a missing API means not in an instance.
local function testInInstance()
  local FlavorCompat = load("retail")
  Wow.stub("IsInInstance", function()
    return true, "party"
  end)
  Assert.equal(FlavorCompat.InInstance(), true, "stubbed after load: read per call")
  Wow.stub("IsInInstance", function()
    return false, "none"
  end)
  Assert.equal(FlavorCompat.InInstance(), false)
  Wow.stub("IsInInstance", nil)
  Assert.equal(FlavorCompat.InInstance(), false, "API missing")
end

-- The player's uiMapID: the API is read per call; a missing API, a secret or a non-number is nil.
local function testPlayerMapID()
  local FlavorCompat = load("forever")
  Wow.stub("C_Map", nil)
  Assert.equal(FlavorCompat.PlayerMapID(), nil, "no C_Map")
  Wow.stub("C_Map", {})
  Assert.equal(FlavorCompat.PlayerMapID(), nil, "no GetBestMapForUnit")
  ---@type any
  local id = 1458 -- what the stub returns: a number, nil, a secret or a string
  Wow.stub("C_Map", {
    GetBestMapForUnit = function(unit)
      Assert.equal(unit, "player")
      return id
    end,
  })
  Assert.equal(FlavorCompat.PlayerMapID(), 1458, "stubbed after load: read per call")
  id = nil
  Assert.equal(FlavorCompat.PlayerMapID(), nil, "no map (loading screen)")
  id = Wow.secret(1458)
  Assert.equal(FlavorCompat.PlayerMapID(), nil, "secret")
  id = "1458"
  Assert.equal(FlavorCompat.PlayerMapID(), nil, "non-number")
end

return function()
  testPlayerMapID()
  testOwnClass()
  testInInstance()
  testIsAfk()
  testIsTestGuid()
  testTestClasses()
  testFlavorKeys()
  testForeverSignals()
  testNoBuildInfoDefaultsToRetail()
  testGameBuild()
  testHasCraftFrame()
  testWrappersPreferNamespacedApis()
  testAddOnMemoryUsage()
  testIsAddOnLoaded()
  testTellWrappers()
  testIsSecretValue()
  testClassOf()
  Wow.reset()
end
