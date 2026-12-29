local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")
local Toc = require("tests.helpers.toc")

local T0 = 1000
local BOB = "Bob-Draenor"
local INFORM, WHISPER = "CHAT_MSG_WHISPER_INFORM", "CHAT_MSG_WHISPER"

-- Names the stubbed issecretvalue reports as secret (a real secret string still has type
-- "string", so only a plain string stub proves the guard comes before any use of it).
local secretNames = {}

-- Real Matcher over the fixture's item index and real Leads; the player is Me-Realm.
-- Install is left to the test. → ns, db.
local function setup(restored, flavor)
  local ns = Fixture.load(flavor or "retail")
  Wow.clock.time = T0
  Wow.stub("UnitName", function()
    return "Me"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return "Realm"
  end)
  Wow.stub("UnitIsAFK", function()
    return false
  end)
  local db
  Fixture.itemIndex(ns, function(captured)
    db = captured
  end)
  ns.PlayerName.Init()
  Wow.stub("issecretvalue", function(value)
    return secretNames[value] == true
  end)
  Fresh.require("Core.FlavorCompat")
  for _, name in ipairs({
    "Model.Greeting",
    "Model.SendGuard",
    "Model.RealmTag",
    "Model.CrafterRank",
    "Model.Leads",
    "Model.GreetAction",
    "Model.WhisperTracker",
  }) do
    ns[string.match(name, "%.(%w+)$")] = Fresh.require(name)
  end
  for i, customer in ipairs(restored or {}) do
    db.leads[i] = { id = i, customer = customer, time = T0, greeted = false, replied = false }
  end
  ns.Leads.Restore(db)
  return ns, db
end

local function newLead(ns, customer, text)
  text = text or "LF plate belt"
  local result = ns.Matcher.Match("trade", text, "Someone-Else")
  return ns.Leads.OnMatch(result, customer, text, "trade", nil)
end

-- Whether the addon's frame listens for the whisper events.
local function registered()
  local frame = Wow.frames[1]
  return frame ~= nil and frame:IsEventRegistered(INFORM), frame ~= nil and frame:IsEventRegistered(WHISPER)
end

-- Three leads of one customer (ids 1 to 3, 3 the newest) and the real GreetAction with its send
-- APIs stubbed. → ns, flags(): the greeted flag of each lead, oldest first.
local function threeLeads()
  local ns, db = setup({ BOB, BOB, BOB })
  Wow.clock.gettime = 50
  local function none() end
  Wow.stub("C_ChatInfo", { SendAddonMessage = none, SendChatMessage = none })
  Wow.stub("ChatFrameUtil", { SendTellWithMessage = none, SendTell = none })
  Wow.stub("CraftAlertDB", db)
  for _, lead in ipairs(db.leads) do
    lead.kind, lead.prof, lead.profName, lead.crafter, lead.message = "profession", 164, "Blacksmithing", "Me-Realm", "LF smith"
  end
  ns.WhisperTracker.Install()
  local function flags()
    return { db.leads[1].greeted, db.leads[2].greeted, db.leads[3].greeted }
  end
  return ns, flags, db.leads
end

-- The game reports our own greeting back with the customer's name only: it belongs to the lead
-- that was greeted, not to the customer's newest one.
local function testOwnEchoMarksNoOtherLead()
  local ns, flags, leads = threeLeads()
  local greeted = 0
  ns.Leads.On("greeted", function()
    greeted = greeted + 1
  end)
  ns.GreetAction.Greet(leads[1], 49)
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Assert.same(flags(), { true, false, false }, "our own echo")
  Assert.equal(greeted, 1, "the ledger counts one")
  Wow.fireEvent(INFORM, "typed by hand", BOB)
  Assert.same(flags(), { true, false, true }, "one echo per greeting: a manual whisper marks the newest")
end

-- Two greetings to one customer before the first echo comes back: each echo is one of ours.
local function testTwoEchoesInFlight()
  local ns, flags, leads = threeLeads()
  ns.GreetAction.Greet(leads[1], 49)
  ns.GreetAction.Greet(leads[2], 49)
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Assert.same(flags(), { true, true, false })
end

-- The greeted lead was dismissed before its echo came: still not a whisper about another lead.
local function testEchoOfDismissedLead()
  local ns, _, leads = threeLeads()
  local newest = leads[3]
  ns.GreetAction.Greet(leads[1], 49)
  ns.Leads.Dismiss(1)
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Assert.equal(newest.greeted, false)
end

-- A send the server dropped has no echo; it must not swallow a whisper typed later.
local function testFailedSendExpires()
  local ns, flags, leads = threeLeads()
  ns.GreetAction.Greet(leads[1], 49)
  Wow.clock.gettime = 56
  Wow.fireEvent(INFORM, "typed by hand", BOB)
  Assert.same(flags(), { true, false, true })
end

-- A whisper box opened from a lead, with the greeting (shift-click) or empty (ctrl-click), and
-- sent by the player greets that lead; the last box opened for the customer counts.
local function testOpenedBoxMarksItsLead()
  local ns, flags, leads = threeLeads()
  ns.GreetAction.Prefill(leads[2])
  Wow.clock.gettime = 90
  Wow.fireEvent(INFORM, "Hi, edited", BOB)
  Assert.same(flags(), { false, true, false }, "prefilled from the middle lead")

  ns, flags, leads = threeLeads()
  ns.GreetAction.Prefill(leads[2])
  ns.GreetAction.Empty(leads[1])
  Wow.fireEvent(INFORM, "hello", BOB)
  Assert.same(flags(), { true, false, false }, "the later box replaces the earlier")

  ns, flags, leads = threeLeads()
  ns.GreetAction.Greet(leads[1], 50) -- shown for 0 s: opens the box instead of sending
  Assert.same(flags(), { false, false, false })
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Assert.same(flags(), { true, false, false }, "a refused greet the player sent")

  ns, flags, leads = threeLeads()
  ns.GreetAction.Prefill(leads[1])
  Wow.clock.gettime = 111
  Wow.fireEvent(INFORM, "typed by hand", BOB)
  Assert.same(flags(), { false, false, true }, "a box left alone for a minute")

  ns, _, leads = threeLeads()
  local newest = leads[3]
  ns.GreetAction.Prefill(leads[1])
  ns.Leads.Dismiss(1)
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Assert.equal(newest.greeted, true, "a box whose lead has left the list")
end

-- A box open for one lead while another is greeted: the greeting's echo is not the box's whisper.
local function testEchoBeforeOpenedBox()
  local ns, flags, leads = threeLeads()
  ns.GreetAction.Prefill(leads[2])
  ns.GreetAction.Greet(leads[1], 49)
  Wow.fireEvent(INFORM, "Hi!", BOB)
  Assert.same(flags(), { true, false, false })
  Wow.fireEvent(INFORM, "Hi, edited", BOB)
  Assert.same(flags(), { true, true, false })
end

return function()
  testOwnEchoMarksNoOtherLead()
  testTwoEchoesInFlight()
  testEchoOfDismissedLead()
  testFailedSendExpires()
  testOpenedBoxMarksItsLead()
  testEchoBeforeOpenedBox()

  -- Whisper events follow the leads: none without a lead, both while one is unexpired.
  local ns = setup()
  ns.WhisperTracker.Install()
  Assert.same({ registered() }, { false, false }, "no lead, no whisper events")
  local lead = newLead(ns, "Bob-Draenor")
  Assert.same({ registered() }, { true, true })
  ns.Leads.Dismiss(lead.id)
  Assert.same({ registered() }, { false, false }, "the last lead is gone")
  newLead(ns, "Bob-Draenor")
  Assert.same({ registered() }, { true, true })
  Wow.clock.time = T0 + 11 * 60
  table.remove(Wow.timers, 1).fn() -- the expiry timer
  Assert.equal(ns.Leads.HasActive(), false)
  Assert.same({ registered() }, { false, false }, "expiry drops them too")

  -- Leads restored before Install still get whisper events.
  ns = setup({ "Bob-Draenor" })
  ns.WhisperTracker.Install()
  Assert.same({ registered() }, { true, true })

  -- In an instance no whisper event is registered, a lead or not (also at login there); the
  -- gate's change (Bootstrap subscribes Refresh) brings them back outside.
  ns = setup({ "Bob-Draenor" })
  local inside = true
  Wow.stub("IsInInstance", function()
    return inside, inside and "party" or "none"
  end)
  ns.WhisperTracker.Install()
  Assert.same({ registered() }, { false, false }, "restored lead, logged in inside an instance")
  Wow.fireEvent(WHISPER, "thanks", "Bob-Draenor")
  Assert.equal(ns.Leads.List()[1].replied, false, "the event never arrives")
  inside = false
  ns.WhisperTracker.Refresh()
  Assert.same({ registered() }, { true, true }, "back outside")
  inside = true
  ns.WhisperTracker.Refresh()
  Assert.same({ registered() }, { false, false }, "entering drops them")
  Wow.stub("IsInInstance", nil)

  -- A whisper to an active lead's customer marks it greeted once, however it was sent;
  -- the realm is added to a bare name.
  ns = setup({ "Bob-Realm", "Cy-Draenor" })
  local greeted = {}
  ns.Leads.On("greeted", function(l)
    greeted[#greeted + 1] = l.customer
  end)
  ns.WhisperTracker.Install()
  Wow.fireEvent(INFORM, "hi", "Bob")
  Wow.fireEvent(INFORM, "hi again", "Bob")
  Assert.same(greeted, { "Bob-Realm" })
  Wow.fireEvent(INFORM, "hi", "Stranger-Draenor")
  Assert.equal(#greeted, 1, "a whisper to somebody without a lead")
  secretNames["Cy-Draenor"] = true
  Wow.fireEvent(INFORM, "hi", "Cy-Draenor")
  Assert.equal(#greeted, 1, "a secret target is skipped")
  secretNames["Cy-Draenor"] = nil
  Wow.fireEvent(INFORM, "hi", "Cy-Draenor")
  Assert.same(greeted, { "Bob-Realm", "Cy-Draenor" })

  -- A whisper from a greeted customer marks the lead replied once; before the greeting it does not.
  ns = setup({ "Bob-Realm", "Cy-Draenor" })
  local replied = {}
  ns.Leads.On("replied", function(l)
    replied[#replied + 1] = l.customer
  end)
  ns.WhisperTracker.Install()
  Wow.fireEvent(WHISPER, "hello", "Bob-Realm")
  Assert.equal(#replied, 0, "not greeted yet")
  ns.Leads.MarkGreeted(1)
  Wow.fireEvent(WHISPER, "hello", "Bob")
  Wow.fireEvent(WHISPER, "still there?", "Bob-Realm")
  Assert.same(replied, { "Bob-Realm" })
  ns.Leads.MarkGreeted(2)
  secretNames["Cy-Draenor"] = true
  Wow.fireEvent(WHISPER, "hello", "Cy-Draenor")
  Assert.same(replied, { "Bob-Realm" }, "a secret sender is skipped")
  secretNames["Cy-Draenor"] = nil
  Wow.fireEvent(WHISPER, "hello", "Nobody-Draenor")
  Assert.equal(#replied, 1)

  -- A newer lead of the same customer does not hide the greeting: the customer's whisper
  -- marks every greeted, unanswered lead of theirs replied (one whisper, one answer).
  ns = setup({ "Bob-Realm" })
  replied = {}
  ns.Leads.On("replied", function(l)
    replied[#replied + 1] = l.id
  end)
  ns.WhisperTracker.Install()
  ns.Leads.MarkGreeted(1)
  local newer = newLead(ns, "Bob-Realm", "LF plate greaves")
  Assert.equal(ns.Leads.FindActiveByCustomer("Bob-Realm"), newer, "the newest lead is not greeted")
  Wow.fireEvent(WHISPER, "hello", "Bob-Realm")
  Assert.same(replied, { 1 }, "the older, greeted lead is answered")
  Assert.equal(newer.replied, false)
  Wow.fireEvent(WHISPER, "again", "Bob-Realm")
  Assert.same(replied, { 1 }, "once per lead")

  -- Two greeted leads of one customer are both answered by one whisper.
  ns = setup({ "Bob-Realm" })
  replied = {}
  ns.Leads.On("replied", function(l)
    replied[#replied + 1] = l.id
  end)
  ns.WhisperTracker.Install()
  newer = newLead(ns, "Bob-Realm", "LF plate greaves")
  ns.Leads.MarkGreeted(1)
  ns.Leads.MarkGreeted(newer.id)
  Wow.fireEvent(WHISPER, "hello", "Bob-Realm")
  table.sort(replied)
  Assert.same(replied, { 1, newer.id })

  -- Forever whispers carry no realm, and neither does the lead's customer.
  ns = setup({ "Bob Smith" }, "forever")
  replied = {}
  ns.Leads.On("replied", function(l)
    replied[#replied + 1] = l.id
  end)
  ns.WhisperTracker.Install()
  Wow.fireEvent(INFORM, "hi", "Bob Smith")
  Wow.fireEvent(WHISPER, "hello", "Bob Smith")
  Assert.same(replied, { 1 })

  -- The addon never listens for addon messages: no shipped file mentions the event.
  for _, path in ipairs(Toc.luaFiles()) do
    local handle = assert(io.open(path, "r"))
    local source = handle:read("*a")
    handle:close()
    Assert.falsy(string.find(source, "CHAT_MSG_ADDON", 1, true), path .. " mentions CHAT_MSG_ADDON")
  end
end
