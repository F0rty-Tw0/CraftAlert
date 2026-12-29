local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local UiFixture = require("tests.helpers.ui_fixture")
local FakeWm = require("tests.helpers.fake_wm_api")

-- The player unticks and re-ticks Craft Alert on WhisperMessenger's Addons page mid-session: refused,
-- CraftAlert's launcher is back; allowed again, it hides and every customer's info line returns. The
-- newest WM says so (onAccessChanged); with an older one, silent, the answer of RefreshPanelBadge is
-- the signal.
local KEY = "CraftAlert"
local SILENT = { connect = true, silentTick = true }

local function boot(fakeOpts, leads)
  local ns, db = UiFixture.load({ leads = leads or 3 })
  local _, wm = FakeWm.install(fakeOpts or SILENT)
  ns.WhisperBridge.Activate()
  ns.WhisperBridge.SyncInfo()
  ns.Launcher.Create()
  return ns, wm, db
end

local function launcherShown(ns)
  local frame = ns.Launcher.Frame()
  return frame ~= nil and frame:IsShown()
end

local function infoCount(wm)
  local count = 0
  for _ in pairs(wm.info[KEY] or {}) do
    count = count + 1
  end
  return count
end

-- WM tells: both directions act at the click, with nothing else happening in between.
local function testWmTells()
  local ns, wm = boot({ connect = true })
  wm.untick(KEY)
  Assert.same({ launcherShown(ns), infoCount(wm) }, { true, 0 }, "refused")
  wm.tick(KEY)
  Assert.same({ launcherShown(ns), infoCount(wm) }, { false, 3 }, "allowed again")
end

local function testLeadChange()
  local ns, wm = boot()
  Assert.same({ launcherShown(ns), infoCount(wm) }, { false, 3 }, "allowed")
  wm.untick(KEY)
  ns.Leads.MarkGreeted(3)
  Assert.same({ launcherShown(ns), infoCount(wm) }, { true, 0 }, "refused")
  ns.Leads.MarkGreeted(2)
  Assert.equal(launcherShown(ns), true, "still refused")
  wm.tick(KEY)
  ns.Leads.MarkGreeted(1)
  Assert.same({ launcherShown(ns), infoCount(wm) }, { false, 3 }, "allowed again")
end

-- Every other moment that asks WM anyway: the gate, a lead seen, and the three router calls.
local function testOtherMoments()
  local moments = {
    gate = function(ns)
      ns.WhisperBridge.OnGate()
    end,
    seen = function(ns)
      ns.Leads.MarkAllSeen({ 1 })
      ns.Leads.List()[3].seen = false
    end,
    toggle = function(ns)
      ns.LeadsWindow.Toggle()
    end,
    config = function(ns)
      ns.LeadsWindow.ToggleSettings()
    end,
    open = function(ns)
      ns.LeadsWindow.Open()
    end,
  }
  for label, moment in pairs(moments) do
    local ns, wm = boot()
    wm.untick(KEY)
    moment(ns)
    Assert.equal(launcherShown(ns), true, label .. ": refused")
    local own = rawget(_G, "CraftAlertLeadsWindow")
    if own then
      Assert.equal(own:IsShown(), true, label .. ": the own window while refused")
      own:Hide()
    end
    wm.tick(KEY)
    moment(ns)
    Assert.same({ launcherShown(ns), infoCount(wm) }, { false, 3 }, label .. ": allowed again")
  end
end

-- A lead arriving is told before its "change": the launcher is back before the toast docks at it.
local function testToastDocksAtLauncher()
  local ns, wm = boot()
  wm.untick(KEY)
  ns.WhisperBridge.ShowLead(ns.Leads.Latest())
  local toast = rawget(_G, "CraftAlertToast")
  Assert.equal(toast:IsShown(), true)
  local _, relativeTo = toast:GetPoint(1)
  Assert.equal(relativeTo, ns.Launcher.Frame(), "docked at the launcher")

  ns, wm = boot()
  wm.untick(KEY)
  ns.WhisperBridge.ShowSummary(2, 0)
  Assert.equal(launcherShown(ns), true, "the away summary too")
end

-- The launcher hides while it shows a lead's icon; the next untick brings back the idle one.
local function testLauncherReturnsIdle()
  local ns, wm = boot()
  Wow.stub("C_TradeSkillUI", {
    GetTradeSkillTexture = function(prof)
      return "tex" .. prof
    end,
  })
  local launcher = rawget(_G, "CraftAlertLauncher")
  wm.untick(KEY)
  ns.WhisperBridge.OnGate()
  local idle = launcher.icon.texture
  local lead = ns.Leads.Latest()
  lead.prof = 197
  ns.WhisperBridge.ShowLead(lead)
  Assert.truthy(launcher.icon.texture ~= idle, "the lead's icon")
  wm.tick(KEY)
  ns.WhisperBridge.OnGate()
  wm.untick(KEY)
  ns.WhisperBridge.OnGate()
  Assert.equal(launcher.icon.texture, idle)
end

-- Unchanged access acts once: no line goes out again on every lead change.
local function testNoResendWhileAllowed()
  local ns, wm = boot()
  local before = #wm.callsTo("SetContactInfo")
  ns.WhisperBridge.OnGate()
  ns.Leads.MarkGreeted(3)
  Assert.equal(#wm.callsTo("SetContactInfo"), before)
end

-- Only the handle's own false is WM's tick. The shared table of an older WM can answer false or nil
-- for other reasons, and a raise says nothing: the launcher stays hidden.
local function testOtherAnswersAreNoSignal()
  local function quiet(label, fakeOpts, breakIt)
    local ns, wm = boot(fakeOpts)
    breakIt(wm)
    ns.Leads.MarkGreeted(3)
    ns.WhisperBridge.OnGate()
    ns.LeadsWindow.Toggle()
    Assert.equal(launcherShown(ns), false, label)
  end
  quiet("shared table, false", {}, function(wm)
    wm.refuse.RefreshPanelBadge = true
  end)
  quiet("shared table, nil", {}, function()
    rawget(_G, "WhisperMessengerAPI").RefreshPanelBadge = function() end
  end)
  quiet("handle, nil", { connect = true }, function()
    rawget(_G, "WhisperMessengerAPI").RefreshPanelBadge = function() end
  end)
  quiet("handle, raise", { connect = true }, function(wm)
    wm.raise.RefreshPanelBadge = true
  end)
end

return function()
  testWmTells()
  testLeadChange()
  testOtherMoments()
  testToastDocksAtLauncher()
  testLauncherReturnsIdle()
  testNoResendWhileAllowed()
  testOtherAnswersAreNoSignal()
  Wow.reset()
end
