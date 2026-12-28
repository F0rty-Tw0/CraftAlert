local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")

local BS = Fixture.BS
local CHANNEL, GUILD, COMMUNITIES = "CHAT_MSG_CHANNEL", "CHAT_MSG_GUILD", "CHAT_MSG_COMMUNITIES_CHANNEL"
local YELL = "CHAT_MSG_YELL"
local SAY = "CHAT_MSG_SAY"
local PLAYER_RESTING = "PLAYER_UPDATE_RESTING"
local WHISPER = "CHAT_MSG_WHISPER"

-- Fresh modules for one flavor, the player Me-Realm resting in a city, Smith-Realm knowing a
-- plate belt. `edit(db)` changes the db before the index is built. Install and the first
-- Evaluate are left to the test; `unbound` leaves Leads without its db, as a Restore that
-- raised at login. → ns, db, state ({ resting = bool } the IsResting stub reads).
local function setup(flavor, edit, unbound)
  local ns = Fixture.load(flavor)
  Wow.clock.time = 1000
  local state = { resting = true }
  Wow.stub("IsResting", function()
    return state.resting
  end)
  Wow.stub("UnitName", function()
    return "Me"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return "Realm"
  end)
  Wow.stub("UnitIsAFK", function()
    return false
  end)
  Fixture.stubItems()
  ns.PlayerName.Init()
  for _, name in ipairs({
    "Core.Localization",
    "Core.ChatPrint",
    "Model.RealmTag",
    "Model.CrafterRank",
    "Model.Leads",
    "Professions.ProfessionList",
    "Core.Status",
    "Core.SilencedLines",
    "Core.ScanGate",
  }) do
    ns[string.match(name, "%.(%w+)$")] = Fresh.require(name)
  end
  local db = ns.Defaults.Db()
  db.characters["Smith-Realm"] = Fixture.character({ BS }, { [1] = { item = 501, name = "Thick Plate Belt", prof = BS } })
  if edit then
    edit(db)
  end
  if not unbound then
    ns.Leads.Restore(db)
  end
  ns.Index.Configure(db, {
    professionOrder = function()
      return { BS }
    end,
  })
  ns.Index.OnRebuilt(ns.Matcher.SetIndex)
  return ns, db, state
end

-- Install, evaluate on each rebuild (as Bootstrap does) and build the index.
local function start(ns, db)
  ns.ScanGate.Install(db)
  ns.Index.OnRebuilt(ns.ScanGate.Evaluate)
  ns.Index.Rebuild()
end

-- The chat events the addon's frame listens for, sorted.
local function listening()
  local names = {}
  for event in pairs(Wow.frames[1] and Wow.frames[1].events or {}) do
    if string.find(event, "^CHAT_MSG_") then
      names[#names + 1] = event
    end
  end
  table.sort(names)
  return names
end

-- A CHAT_MSG_CHANNEL payload (spec §6.1; Blizzard's order: text, sender, language, channel
-- name, sender again, flags, zone channel ID, channel index, base name, language ID, line ID, guid).
local function fireChannel(text, sender, zoneChannelID, guid)
  Wow.fireEvent(CHANNEL, text, sender, "", "2. Trade - City", sender, "", zoneChannelID, 2, "Trade - City", 0, 1, guid)
end

-- Makes FlavorCompat.issecretvalue (read on each call by ScanGate) true for `secret` only, as a
-- chat lockdown would for one payload value. → a function that puts the real one back.
local function secretOnly(ns, secret)
  local compat = ns.FlavorCompat
  local real = compat.issecretvalue
  local function set(fn)
    compat.issecretvalue = fn
  end
  set(function(value)
    return value == secret
  end)
  return function()
    set(real)
  end
end

-- Delivers one Trade line from Bob with the player on `mapID` (C_Map stubbed) and the
-- hideOtherCities setting at `hide` (nil keeps the default). The real Matcher tokenizes the line,
-- so a buffer the filter reads after Match is the one that line left. → Leads.OnMatch calls, lastStop.
local function otherCityRow(flavor, mapID, text, hide)
  local ns, db = setup(flavor)
  if hide ~= nil then
    db.settings.hideOtherCities = hide
  end
  Wow.stub("C_Map", {
    GetBestMapForUnit = function()
      return mapID
    end,
  })
  start(ns, db)
  local calls = 0
  local onMatch = ns.Leads.OnMatch
  ns.Leads.OnMatch = function(...)
    calls = calls + 1
    return onMatch(...)
  end
  fireChannel(text, "Bob-Draenor", 2, nil)
  ns.Leads.OnMatch = onMatch
  return calls, ns.Matcher.lastStop
end

-- Spec §6: a matched line naming only another capital is dropped before Leads, on Forever and
-- Classic, with the setting on, while the player stands in a capital (1458 Undercity, 1454
-- Orgrimmar, 1415 a field zone). Every other cell reaches Leads.
local function testOtherCity()
  local ORG = "LF thick plate belt in org"
  local rows = {
    { "retail", 1458, ORG, nil, 1, "Retail never filters" },
    { "forever", 1458, ORG, false, 1, "setting off" },
    { "forever", 1415, ORG, nil, 1, "not in a capital" },
    { "forever", nil, ORG, nil, 1, "map unknown" },
    { "forever", 1454, ORG, nil, 1, "own capital" },
    { "forever", 1458, "LF thick plate belt in org or uc", nil, 1, "own capital named too" },
    { "forever", 1458, "LF thick plate belt", nil, 1, "no capital named" },
    { "forever", 1458, ORG, nil, 0, "another capital: dropped" },
    { "tbc", 1458, ORG, nil, 0, "Classic too" },
  }
  for _, row in ipairs(rows) do
    local flavor, mapID, text, hide, expected, label = unpack(row)
    local calls, stop = otherCityRow(flavor, mapID, text, hide)
    Assert.equal(calls, expected, label)
    if expected == 0 then
      Assert.equal(stop, "otherCity", label)
    else
      Assert.equal(stop, "match", label)
    end
  end
end

-- A Battle.net community carries the sender's Battle.net name and account ID (the argument after
-- the guid): there is no character to whisper, so no lead. 0 or nothing is a character.
local function testBattleNetCommunity()
  local function leadsFor(bnSenderID, isSecret)
    local ns, db = setup("retail", function(edited)
      edited.settings.channels.communities = true
    end)
    start(ns, db)
    local restore = isSecret and secretOnly(ns, bnSenderID)
    Wow.fireEvent(COMMUNITIES, "LF thick plate belt", "Bob-Draenor", "", "", "", "", 0, 0, "", 0, 1, nil, bnSenderID)
    if restore then
      restore()
    end
    return #ns.Leads.List()
  end
  Assert.equal(leadsFor(77), 0, "a Battle.net account")
  Assert.equal(leadsFor(0, true), 0, "a secret account ID")
  Assert.equal(leadsFor(0), 1, "a character")
  Assert.equal(leadsFor(nil), 1, "a caller without the argument")
end

-- A line the "nobody can make it" check stopped is kept for `/ca silenced`; any other stop is not,
-- and neither reaches Leads.
local function testSilencedLines()
  local ns, db = setup("forever")
  start(ns, db)
  local added, onMatch = {}, 0
  ns.SilencedLines.Add = function(...)
    added[#added + 1] = { ... }
  end
  ns.Leads.OnMatch = function()
    onMatch = onMatch + 1
  end
  local function deliver(stop, result, guid)
    ns.Matcher.Match = function()
      ns.Matcher.lastStop = stop
      return result
    end
    fireChannel("LF enchanter crusader", "Bob", 2, guid)
  end
  deliver("nomatch", nil)
  Assert.same({ added, onMatch }, { {}, 0 }, "another stop is not kept")
  deliver("cannotMake", nil)
  Assert.same({ added, onMatch }, { { { "Bob", "LF enchanter crusader", false } }, 0 })
  deliver("match", {})
  Assert.same({ #added, onMatch }, { 1, 1 }, "a match goes to Leads only")
  local testGuid = "Player-0-CRAFTALERTTEST-1"
  deliver("cannotMake", nil, testGuid)
  Assert.equal(added[2][3], true, "a /ca test line is marked")
  local restore = secretOnly(ns, testGuid)
  deliver("cannotMake", nil, testGuid)
  restore()
  Assert.equal(added[3][3], false, "a secret GUID is never inspected")
end

return function()
  testBattleNetCommunity()
  testSilencedLines()

  -- ChannelKey owns the event-to-channel mapping: zone channel IDs for CHAT_MSG_CHANNEL (never
  -- the base name), one event each for guild, communities, yell and say, nil for anything else.
  local ns = setup("retail")
  local ChannelKey = ns.ScanGate.ChannelKey
  Assert.equal(ChannelKey(CHANNEL, "Trade - City", 2), "trade")
  Assert.equal(ChannelKey(CHANNEL, "Trade - English", 2), "trade", "the base name is never compared")
  Assert.equal(ChannelKey(CHANNEL, "Trade (Local) - City", 46), "trade", "Forever's second Trade channel")
  Assert.equal(ChannelKey(CHANNEL, "Whatever", 42), "services")
  Assert.equal(ChannelKey(CHANNEL, "General - City", 1), "general")
  Assert.equal(ChannelKey(CHANNEL, "LookingForGroup", 26), "lfg")
  Assert.equal(ChannelKey(CHANNEL, "Custom", 0), nil, "a custom channel has zone ID 0")
  Assert.equal(ChannelKey(CHANNEL, "Trade - City", nil), nil)
  Assert.equal(ChannelKey(CHANNEL, "LocalDefense - City", 22), nil)
  Assert.equal(ChannelKey(GUILD, nil, 0), "guild")
  Assert.equal(ChannelKey(COMMUNITIES, nil, 0), "communities")
  Assert.equal(ChannelKey(YELL, nil, 0), "yell")
  Assert.equal(ChannelKey(SAY, nil, 0), "say")
  Assert.equal(ChannelKey("CHAT_MSG_MONSTER_YELL", nil, 0), nil, "an NPC's yell")
  Assert.equal(ChannelKey("CHAT_MSG_MONSTER_SAY", nil, 0), nil, "an NPC's say")
  -- A secret zone channel ID (chat lockdown) is never used as a key: the line is skipped.
  local restoreSecret = secretOnly(ns, 2)
  Assert.equal(ChannelKey(CHANNEL, "Trade - City", 2), nil, "secret zone channel ID")
  restoreSecret()
  -- A channel the flavor does not have is ignored.
  ns = setup("tbc")
  Assert.equal(ns.ScanGate.ChannelKey(CHANNEL, "Trade - City", 2), "trade")
  Assert.equal(ns.ScanGate.ChannelKey(CHANNEL, "Services", 42), nil)
  Assert.equal(ns.ScanGate.ChannelKey(COMMUNITIES, nil, 0), nil)
  Assert.equal(ns.ScanGate.ChannelKey(YELL, nil, 0), "yell")
  ns = setup("forever")
  Assert.equal(ns.ScanGate.ChannelKey(CHANNEL, "Services", 42), "services")
  Assert.equal(ns.ScanGate.ChannelKey(CHANNEL, "LookingForGroup", 26), nil)
  Assert.equal(ns.ScanGate.ChannelKey(COMMUNITIES, nil, 0), "communities")

  -- Active while enabled, the index has entries and the player rests; then the enabled chat
  -- events are registered, and only those.
  local db, resting
  ns, db, resting = setup("retail")
  Assert.same(listening(), {}, "nothing listens before the first evaluation")
  start(ns, db)
  Assert.equal(ns.ScanGate.IsActive(), true)
  Assert.same(listening(), { CHANNEL, SAY, YELL })
  Assert.same(ns.ScanGate.State(), {
    active = true,
    reason = nil,
    channels = { "Trade", "Services", "General", "Yell", "Say" },
    recipeCount = 1,
    crafterCount = 1,
    unreadProfession = nil,
  })

  -- Guild, communities, yell and say have events of their own; a channel switched off drops its event.
  db.settings.channels.guild = true
  db.settings.channels.communities = true
  ns.ScanGate.Evaluate()
  Assert.same(listening(), { CHANNEL, COMMUNITIES, GUILD, SAY, YELL })
  Assert.same(ns.ScanGate.State().channels, { "Trade", "Services", "General", "Guild", "Communities", "Yell", "Say" })
  db.settings.channels.yell = false
  ns.ScanGate.Evaluate()
  Assert.same(listening(), { CHANNEL, COMMUNITIES, GUILD, SAY }, "Yell off drops its event")
  db.settings.channels.say = false
  ns.ScanGate.Evaluate()
  Assert.same(listening(), { CHANNEL, COMMUNITIES, GUILD }, "Say off drops its event")
  db.settings.channels.guild = false
  db.settings.channels.communities = false
  db.settings.channels.trade = false
  db.settings.channels.services = false
  db.settings.channels.general = false
  ns.ScanGate.Evaluate()
  Assert.same(listening(), {}, "no channel left: no event")
  db.settings.channels.general = true
  db.settings.channels.lfg = true
  ns.ScanGate.Evaluate()
  Assert.same(listening(), { CHANNEL })
  Assert.same(ns.ScanGate.State().channels, { "General", "LookingForGroup" })

  -- The resting gate: leaving the city pauses, the setting can lift it.
  db.settings.channels.trade = true
  ns.ScanGate.Evaluate()
  resting.resting = false
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.IsActive(), false)
  Assert.equal(ns.ScanGate.State().reason, "noTrade")
  Assert.same(listening(), {}, "paused: no public chat event")
  db.settings.onlyResting = false
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.IsActive(), true)
  db.settings.onlyResting = true
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.IsActive(), false)

  -- The enable setting beats everything; an empty index names the first unread profession.
  resting.resting = true
  db.settings.enable = false
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.State().reason, "disabled")
  Assert.same(listening(), {})
  ns, db, resting = setup("retail", function(d)
    d.characters["Smith-Realm"] = nil
    d.characters["Me-Realm"] = Fixture.character({ BS, 333 }, {})
    d.characters["Me-Realm"].professions[BS] = { name = "Blacksmithing", primary = true, read = false }
    d.characters["Me-Realm"].professions[333] = { name = "Enchanting", primary = true, read = false }
  end)
  start(ns, db)
  resting.resting = false
  ns.ScanGate.Evaluate()
  local paused = ns.ScanGate.State()
  Assert.equal(paused.reason, "empty", "an empty index outranks the resting gate")
  Assert.equal(paused.unreadProfession, "Blacksmithing")
  Assert.equal(paused.recipeCount, 0)
  -- Reading that profession with nothing to index keeps the "empty" pause but names the next one:
  -- listeners hear it, so the empty pane stops naming a read profession. Reading the last one
  -- (none left to name) is a change too.
  local named = {}
  ns.ScanGate.OnChange(function(_, state)
    named[#named + 1] = state.unreadProfession or false
  end)
  db.characters["Me-Realm"].professions[BS].read = true
  ns.ScanGate.Evaluate()
  ns.ScanGate.Evaluate()
  Assert.same(named, { "Enchanting" }, "another unread profession is a change, the same one is not")
  db.characters["Me-Realm"].professions[333].read = true
  ns.ScanGate.Evaluate()
  Assert.same(named, { "Enchanting", false }, "no unread profession left is a change")

  -- While the first index of the session is still being built (the sliced login build), the
  -- gate says so instead of "empty"; the enable setting still beats it. Without the job and
  -- without an index (a build that raised) it is "empty" again.
  ns, db = setup("retail")
  ns.ScanGate.Install(db)
  ns.Index.OnRebuilt(ns.ScanGate.Evaluate)
  ns.Index.RequestRebuild("login")
  ns.ScanGate.Evaluate()
  local building = ns.ScanGate.State()
  Assert.equal(building.reason, "building")
  Assert.equal(building.unreadProfession, nil)
  db.settings.enable = false
  Assert.equal(ns.ScanGate.State().reason, "disabled", "disabled beats building")
  db.settings.enable = true
  Wow.stub("IsInInstance", function()
    return true, "party"
  end)
  Assert.equal(ns.ScanGate.State().reason, "instance", "instance beats building")
  Wow.stub("IsInInstance", function()
    return false, "none"
  end)
  ns.Slicer.Cancel("index")
  Assert.equal(ns.ScanGate.State().reason, "empty", "no job and no index")
  ns.Index.RequestRebuild("login")
  ns.Slicer.Drain()
  Assert.equal(ns.ScanGate.State().reason, nil, "the build landed")
  Assert.equal(ns.ScanGate.IsActive(), true)
  -- An unread profession is named only once the build shows the index empty, not while it runs.
  ns, db = setup("retail", function(d)
    d.characters["Smith-Realm"] = nil
    d.characters["Me-Realm"] = Fixture.character({ BS }, {})
    d.characters["Me-Realm"].professions[BS] = { name = "Blacksmithing", primary = true, read = false }
  end)
  ns.ScanGate.Install(db)
  ns.Index.RequestRebuild("login")
  Assert.equal(ns.ScanGate.State().unreadProfession, nil, "building names no profession to open")
  ns.Slicer.Drain()
  Assert.equal(ns.ScanGate.State().reason, "empty")
  Assert.equal(ns.ScanGate.State().unreadProfession, "Blacksmithing")

  -- Settings pages and Bootstrap evaluate before Install ran: paused, no error.
  ns = setup("retail")
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.IsActive(), false)
  Assert.same(listening(), {})
  Assert.equal(ns.ScanGate.State().reason, "notStarted", "not installed is not switched off")

  -- Leads without its db (its Restore raised at login) would drop every match: nothing listens,
  -- and the status says the addon did not start.
  ns, db = setup("retail", nil, true)
  start(ns, db)
  Assert.equal(ns.ScanGate.IsActive(), false)
  Assert.equal(ns.ScanGate.State().reason, "notStarted")
  Assert.same(listening(), {})

  -- Install re-evaluates on PLAYER_UPDATE_RESTING and ZONE_CHANGED_NEW_AREA.
  ns, db, resting = setup("retail")
  start(ns, db)
  resting.resting = false
  Wow.fireEvent(PLAYER_RESTING)
  Assert.equal(ns.ScanGate.IsActive(), false)
  resting.resting = true
  Wow.fireEvent("ZONE_CHANGED_NEW_AREA")
  Assert.equal(ns.ScanGate.IsActive(), true)

  -- OnChange fires once per transition (the first evaluation counts), with (active, state).
  ns, db, resting = setup("retail")
  local changes = {}
  ns.ScanGate.OnChange(function(active, state)
    changes[#changes + 1] = { active, state.reason }
  end)
  start(ns, db)
  ns.ScanGate.Evaluate()
  ns.Index.Rebuild()
  Assert.same(changes, { { true, nil } }, "same state again: no event")
  resting.resting = false
  Wow.fireEvent(PLAYER_RESTING)
  Wow.fireEvent("ZONE_CHANGED_NEW_AREA")
  resting.resting = true
  Wow.fireEvent(PLAYER_RESTING)
  Assert.same(changes, { { true, nil }, { false, "noTrade" }, { true, nil } })
  ns, db, resting = setup("retail")
  resting.resting = false
  changes = {}
  ns.ScanGate.OnChange(function(active, state)
    changes[#changes + 1] = { active, state.reason }
  end)
  start(ns, db)
  Assert.same(changes, { { false, "noTrade" } }, "a first evaluation that pauses is reported too")

  -- In an instance nothing is scanned, whatever else holds; PLAYER_ENTERING_WORLD re-evaluates,
  -- and a reason change while paused is reported too.
  ns, db, resting = setup("retail")
  local inside = false
  Wow.stub("IsInInstance", function()
    return inside, inside and "party" or "none"
  end)
  changes = {}
  ns.ScanGate.OnChange(function(active, state)
    changes[#changes + 1] = { active, state.reason }
  end)
  start(ns, db)
  inside = true
  db.settings.enable = false
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.State().reason, "instance", "instance beats disabled")
  Assert.same(listening(), {})
  inside = false
  db.settings.enable = true
  Wow.fireEvent("PLAYER_ENTERING_WORLD")
  Assert.equal(ns.ScanGate.IsActive(), true)
  resting.resting = false
  Wow.fireEvent(PLAYER_RESTING)
  inside = true
  Wow.fireEvent("PLAYER_ENTERING_WORLD")
  inside = false
  Wow.fireEvent("PLAYER_ENTERING_WORLD")
  Assert.same(changes, {
    { true, nil },
    { false, "instance" },
    { true, nil },
    { false, "noTrade" },
    { false, "instance" },
    { false, "noTrade" },
  })

  -- Where a Trade channel exists: one joined, not disabled, whose zone channel ID is 2, whatever
  -- slot it sits on. Without GetChannelList or the channel info API, IsResting decides.
  ns, db, resting = setup("retail")
  local channelList = { 1, "General", false, 3, "Trade", false }
  Wow.stub("GetChannelList", function()
    return unpack(channelList)
  end)
  local zoneIDs = { General = 1, Trade = 2, LocalDefense = 22 }
  Wow.stub("C_ChatInfo", {
    GetChannelInfoFromIdentifier = function(name)
      return zoneIDs[name] and { zoneChannelID = zoneIDs[name] } or nil
    end,
  })
  resting.resting = false
  start(ns, db)
  Assert.equal(ns.ScanGate.IsActive(), true, "Trade on slot 3 counts; resting is not asked")
  -- CHANNEL_UI_UPDATE re-evaluates: IsActive is the stored result, State() would recompute.
  channelList[6] = true
  Wow.fireEvent("CHANNEL_UI_UPDATE")
  Assert.equal(ns.ScanGate.IsActive(), false, "Trade disabled here")
  Assert.equal(ns.ScanGate.State().reason, "noTrade")
  channelList[6] = false
  Wow.fireEvent("CHANNEL_UI_UPDATE")
  Assert.equal(ns.ScanGate.IsActive(), true, "Trade joined again (late join at login)")
  channelList = { 1, "General", false, 2, "LocalDefense", false }
  Wow.fireEvent("CHANNEL_UI_UPDATE")
  Assert.equal(ns.ScanGate.IsActive(), false, "no Trade joined")
  Assert.equal(ns.ScanGate.State().reason, "noTrade")
  -- Secret channel values (chat lockdown) are skipped, never tested: issecretvalue marks the
  -- name, the disabled flag, then the zone channel ID of a joined Trade.
  channelList = { 1, "General", false, 3, "Trade", false }
  for label, secret in pairs({ name = "Trade", disabled = false, zoneChannelID = 2 }) do
    local restore = secretOnly(ns, secret)
    Wow.fireEvent("CHANNEL_UI_UPDATE")
    Assert.equal(ns.ScanGate.IsActive(), false, "secret " .. label .. " skipped")
    restore()
    Wow.fireEvent("CHANNEL_UI_UPDATE")
    Assert.equal(ns.ScanGate.IsActive(), true, "plain Trade counts")
  end
  db.settings.onlyResting = false
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.IsActive(), true, "setting off: scans without Trade")
  -- Never asked in an instance.
  Wow.stub("GetChannelList", function()
    error("GetChannelList called in an instance")
  end)
  Wow.stub("IsInInstance", function()
    return true, "party"
  end)
  db.settings.onlyResting = true
  ns.ScanGate.Evaluate()
  Assert.equal(ns.ScanGate.State().reason, "instance")
  Wow.stub("IsInInstance", nil)
  Wow.stub("GetChannelList", nil)
  Wow.stub("C_ChatInfo", nil)

  -- The status line prints to chat once, the first time scanning activates in a session.
  ns, db, resting = setup("retail")
  resting.resting = false
  start(ns, db)
  Assert.equal(#Wow.chat, 0, "paused: nothing printed")
  resting.resting = true
  Wow.fireEvent(PLAYER_RESTING)
  Assert.equal(#Wow.chat, 1)
  Assert.equal(Wow.chat[1], "|cffffd100Craft Alert:|r Listening in Trade, Services, General, Yell, Say — 1 recipe, 1 crafter")
  resting.resting = false
  Wow.fireEvent(PLAYER_RESTING)
  resting.resting = true
  Wow.fireEvent(PLAYER_RESTING)
  Assert.equal(#Wow.chat, 1, "later activations stay quiet")

  -- Chat lines reach the Matcher and Leads only while scanning; the channel key, the sender
  -- and the sender's GUID travel along.
  ns, db, resting = setup("retail")
  start(ns, db)
  local seenGuid
  local match = ns.Matcher.Match
  ns.Matcher.Match = function(key, text, sender, guid)
    seenGuid = guid
    return match(key, text, sender, guid)
  end
  fireChannel("LF plate belt", "Bob-Draenor", 2, "Player-1-0A")
  Assert.equal(seenGuid, "Player-1-0A")
  ns.Matcher.Match = match
  local lead = ns.Leads.Latest()
  Assert.equal(lead.customer, "Bob-Draenor")
  Assert.equal(lead.channel, "trade")
  Assert.equal(lead.guid, "Player-1-0A")
  Assert.equal(lead.itemID, 501)
  fireChannel("LF plate belt", "Cy-Draenor", 26, nil) -- LookingForGroup is off
  fireChannel("LF plate belt", "Di-Draenor", 22, nil) -- LocalDefense is no channel of ours
  fireChannel("LF plate belt", "Me-Realm", 2, nil) -- the player
  Assert.equal(#ns.Leads.List(), 1)
  resting.resting = false
  Wow.fireEvent(PLAYER_RESTING)
  fireChannel("LF plate belt", "Ed-Draenor", 2, nil)
  Assert.equal(#ns.Leads.List(), 1, "paused: the event never arrives")
  resting.resting = true
  Wow.fireEvent(PLAYER_RESTING)
  Wow.fireEvent(GUILD, "LF plate belt", "Fay-Draenor", "", "", "", "", 0, 0, "", 0, 1, nil)
  Assert.equal(#ns.Leads.List(), 1, "guild chat is off")
  db.settings.channels.guild = true
  ns.Index.Rebuild()
  Wow.fireEvent(GUILD, "LF plate belt", "Fay-Draenor", "", "", "", "", 0, 0, "", 0, 1, nil)
  Assert.equal(ns.Leads.Latest().channel, "guild")

  -- SetHandler swaps what the frame calls; nil restores HandleChat.
  local seen = {}
  ns.ScanGate.SetHandler(function(event, text, sender, ...)
    seen[#seen + 1] = { event, text, sender, select("#", ...) }
  end)
  fireChannel("LF plate belt", "Gus-Draenor", 2, nil)
  Assert.same(seen, { { CHANNEL, "LF plate belt", "Gus-Draenor", 10 } }, "the full payload arrives")
  Assert.equal(ns.Leads.Latest().channel, "guild", "HandleChat did not run")
  ns.ScanGate.SetHandler(nil)
  fireChannel("LF plate belt", "Gus-Draenor", 2, nil)
  Assert.equal(#seen, 1)
  Assert.equal(ns.Leads.Latest().customer, "Gus-Draenor")

  -- Deliver calls the current handler with the event and payload; nil handler reaches HandleChat.
  local delivered
  ns.ScanGate.SetHandler(function(...)
    delivered = { ... }
  end)
  ns.ScanGate.Deliver(CHANNEL, "a", "b")
  Assert.same(delivered, { CHANNEL, "a", "b" })
  ns.ScanGate.SetHandler(nil)
  ns.ScanGate.Deliver(CHANNEL, "LF plate belt", "Hal-Draenor", "", "2. Trade", "Hal-Draenor", "", 2, 2, "Trade", 0, 1, nil)
  Assert.equal(ns.Leads.Latest().customer, "Hal-Draenor", "Deliver reaches HandleChat")

  -- A yell or a say makes a lead like a Trade line, with the speaker's GUID; the player's own one,
  -- one while paused and one with its channel switched off make none.
  for channel, event in pairs({ yell = YELL, say = SAY }) do
    local function speak(sender, guid)
      Wow.fireEvent(event, "LF plate belt", sender, "", "", "", "", 0, 0, "", 0, 1, guid)
    end
    ns, db, resting = setup("retail")
    start(ns, db)
    speak("Ivy-Draenor", "Player-1-0B")
    Assert.equal(ns.Leads.Latest().customer, "Ivy-Draenor", channel)
    Assert.equal(ns.Leads.Latest().channel, channel)
    Assert.equal(ns.Leads.Latest().guid, "Player-1-0B", channel)
    speak("Me-Realm", nil)
    resting.resting = false
    Wow.fireEvent(PLAYER_RESTING)
    speak("Jo-Draenor", nil)
    resting.resting = true
    Wow.fireEvent(PLAYER_RESTING)
    db.settings.channels[channel] = false
    ns.Index.Rebuild()
    speak("Kim-Draenor", nil)
    Assert.equal(#ns.Leads.List(), 1, "only Ivy's " .. channel .. " counts")
  end

  -- Whisper events are not the scan's business.
  Assert.falsy(Wow.frames[1]:IsEventRegistered(WHISPER))

  testOtherCity()
end
