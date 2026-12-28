-- Resettable WoW API stubs for plain-Lua tests and tools/sim.lua.
--   Wow.reset()             restore every stubbed global, then install the defaults below
--   Wow.stub(name, value)   set _G[name] (restored by the next reset)
--   Wow.fireEvent(e, ...)   fire e on every stub frame that registered it
--   Wow.runTimers()         run queued C_Timer.After callbacks (lowest delay first)
--   Wow.runTimer(d)         run the first queued callback with delay d; whether there was one
--   Wow.runFrames()         run the delay-0 callbacks until none is left: frames until no Slicer job runs
--   Wow.delays()            the delays above 0 of the queued callbacks, sorted
--   Wow.pendingTimers(d)    how many queued C_Timer.After callbacks have delay d
--   Wow.newTimers()         add C_Timer.NewTimer to the stub; its handle's Cancel drops the queued entry
--   Wow.secret(v)           wrap v so issecretvalue(wrapper) is true
--   Wow.itemRefs            the calls to the stubbed SetItemRef: { link, text, button, frame }
--   Wow.menu                the last MenuUtil.CreateContextMenu: { owner, entries = { { kind, text, ... } } }
local Widgets = require("tests.helpers.widgets")

local Wow = {}

local MAX_TIMER_PASSES = 1000

local saved = {}
local secrets = setmetatable({}, { __mode = "k" })

Wow.frames = {}
Wow.timers = {}
Wow.chat = {}
Wow.itemRefs = {}
Wow.menu = { entries = {} }
Wow.clock = { gettime = 0, time = 0, profile = 0 }
Wow.combat = false -- what InCombatLockdown() returns

function Wow.stub(name, value)
  if saved[name] == nil then
    saved[name] = { original = rawget(_G, name) }
  end
  rawset(_G, name, value)
end

function Wow.secret(value)
  local wrapper = { value = value }
  secrets[wrapper] = true
  return wrapper
end

-- As the client: OnShow or OnHide (then its hooks) runs on a frame that becomes visible or stops
-- being visible, and on each of its shown descendants, so hiding UIParent (Alt+Z) or a window, or
-- showing it again, reaches the addon's frames.
local function fireTree(frame, script)
  Widgets.fire(frame, script)
  for _, child in ipairs(Wow.frames) do
    if child.parent == frame and child.shown then
      fireTree(child, script)
    end
  end
end

-- Frames start shown, as in the client; Widgets adds the region and child-creation methods.
local function newFrame(frameType, name, parent, template)
  local frame = { frameType = frameType, name = name, parent = parent, template = template, events = {}, scripts = {}, hooks = {}, shown = true }
  Widgets.extend(frame)

  function frame:RegisterEvent(event)
    self.events[event] = true
  end

  function frame:UnregisterEvent(event)
    self.events[event] = nil
  end

  function frame:IsEventRegistered(event)
    return self.events[event] == true
  end

  function frame:SetScript(scriptName, fn)
    self.scripts[scriptName] = fn
  end

  function frame:GetScript(scriptName)
    return self.scripts[scriptName]
  end

  function frame:HookScript(scriptName, fn)
    self.hooks[scriptName] = self.hooks[scriptName] or {}
    table.insert(self.hooks[scriptName], fn)
  end

  function frame:Show()
    local wasVisible = self:IsVisible()
    self.shown = true
    if not wasVisible and self:IsVisible() then
      fireTree(self, "OnShow")
    end
  end

  -- As the client: OnHide (then its hooks) runs when a visible frame hides, then on each shown
  -- descendant.
  function frame:Hide()
    local wasVisible = self:IsVisible()
    self.shown = false
    if wasVisible then
      fireTree(self, "OnHide")
    end
  end

  function frame:IsShown()
    return self.shown
  end

  function frame:GetParent()
    return self.parent
  end

  -- As the client: shown, and so is every parent (UIParent:Hide() is Alt+Z).
  function frame:IsVisible()
    return self.shown and (self.parent == nil or self.parent:IsVisible())
  end

  -- Fire(event, ...) runs the OnEvent script as the client would; a no-op unless registered.
  function frame:Fire(event, ...)
    local onEvent = self.scripts.OnEvent
    if self.events[event] and onEvent then
      onEvent(self, event, ...)
    end
  end

  table.insert(Wow.frames, frame)
  if name then
    Wow.stub(name, frame) -- Wow.reset() removes it again
  end
  return frame
end

function Wow.fireEvent(event, ...)
  for _, frame in ipairs(Wow.frames) do
    frame:Fire(event, ...)
  end
end

local function sortedPending()
  table.sort(Wow.timers, function(a, b)
    if a.delay ~= b.delay then
      return a.delay < b.delay
    end
    return a.seq < b.seq
  end)
  return Wow.timers
end

function Wow.runTimers()
  for _ = 1, MAX_TIMER_PASSES do
    local pending = sortedPending()
    if #pending == 0 then
      return
    end
    local timer = table.remove(pending, 1)
    timer.fn()
  end
  error("Wow.runTimers: timers keep re-arming", 2)
end

function Wow.runTimer(delay)
  for i, timer in ipairs(Wow.timers) do
    if timer.delay == delay then
      table.remove(Wow.timers, i).fn()
      return true
    end
  end
  return false
end

function Wow.runFrames()
  while Wow.runTimer(0) do
  end
end

function Wow.delays()
  local result = {}
  for _, timer in ipairs(Wow.timers) do
    if timer.delay > 0 then
      result[#result + 1] = timer.delay
    end
  end
  table.sort(result)
  return result
end

-- Not in the default stub: Core/WhoCity acts differently when the client has NewTimer.
function Wow.newTimers()
  local api = rawget(_G, "C_Timer") -- rawget: the language server knows no type for it, so no duplicate field
  function api.NewTimer(delay, fn)
    api.After(delay, fn)
    local entry = Wow.timers[#Wow.timers]
    return {
      Cancel = function()
        for i, timer in ipairs(Wow.timers) do
          if timer == entry then
            table.remove(Wow.timers, i)
            return
          end
        end
      end,
    }
  end
end

function Wow.pendingTimers(delay)
  local count = 0
  for _, timer in ipairs(Wow.timers) do
    if timer.delay == delay then
      count = count + 1
    end
  end
  return count
end

-- FrameXML's shared GameTooltip, present in every client before any addon loads. An addon call on
-- it taints it in 12.0 (UI/Tooltip.lua), so here any field read raises: the addon uses its own.
local function newTooltipTrap()
  return setmetatable({}, {
    __index = function(_, key)
      error("the addon touched the shared GameTooltip: " .. tostring(key), 2)
    end,
  })
end

-- The font colours the client defines before FrameXML loads (not in the FrameXML sources).
local function newColor(r, g, b)
  return {
    GetRGB = function()
      return r, g, b
    end,
  }
end

-- Blizzard_SharedXML/SharedTooltipTemplates.lua:116-171, loaded on every flavour: the tooltip
-- line helpers, each ending in tooltip:AddLine as there.
local function installTooltipHelpers()
  Wow.stub("NORMAL_FONT_COLOR", newColor(1, 0.82, 0))
  Wow.stub("HIGHLIGHT_FONT_COLOR", newColor(1, 1, 1))
  Wow.stub("GREEN_FONT_COLOR", newColor(0.1, 1, 0.1))
  local function addColoredLine(tooltip, text, color, wrap, leftOffset)
    local r, g, b = color:GetRGB()
    if wrap == nil then
      wrap = true
    end
    tooltip:AddLine(text, r, g, b, wrap, leftOffset)
  end
  Wow.stub("GameTooltip_AddColoredLine", addColoredLine)
  Wow.stub("GameTooltip_AddBlankLineToTooltip", function(tooltip)
    tooltip:AddLine(" ")
  end)
  Wow.stub("GameTooltip_SetTitle", function(tooltip, text, overrideColor, wrap)
    tooltip:ClearLines()
    addColoredLine(tooltip, text, overrideColor or _G["HIGHLIGHT_FONT_COLOR"], wrap)
  end)
  Wow.stub("GameTooltip_AddHighlightLine", function(tooltip, text, wrap, leftOffset)
    addColoredLine(tooltip, text, _G["HIGHLIGHT_FONT_COLOR"], wrap, leftOffset)
  end)
  Wow.stub("GameTooltip_AddInstructionLine", function(tooltip, text, wrap, leftOffset)
    addColoredLine(tooltip, text, _G["GREEN_FONT_COLOR"], wrap, leftOffset)
  end)
end

-- Blizzard_Menu/MenuUtil.lua: CreateContextMenu runs the generator on a root description at once;
-- each element the generator adds lands in Wow.menu.entries.
local function newMenuUtil()
  local function add(kind, text, isSelected, setSelected, data)
    local entry = { kind = kind, text = text, isSelected = isSelected, setSelected = setSelected, data = data }
    table.insert(Wow.menu.entries, entry)
    return entry
  end
  local root = {}
  function root:CreateTitle(text)
    return add("title", text)
  end
  function root:CreateRadio(text, isSelected, setSelected, data)
    return add("radio", text, isSelected, setSelected, data)
  end
  function root:CreateDivider()
    return add("divider")
  end
  return {
    CreateContextMenu = function(owner, generator)
      Wow.menu = { owner = owner, entries = {} }
      generator(owner, root)
    end,
  }
end

local timerSeq = 0
local function installDefaults()
  Wow.stub("GameTooltip", newTooltipTrap())
  installTooltipHelpers()
  Wow.stub("CreateFrame", newFrame)
  Wow.stub("UIParent", newFrame("Frame", nil))
  table.remove(Wow.frames) -- UIParent never registers events; keep Wow.frames to the addon's frames
  _G["UIParent"]:SetSize(1920, 1080)
  _G["UIParent"].center = { 960, 540 }
  Wow.stub("C_Texture", {
    GetAtlasInfo = function()
      return { width = 1, height = 1 }
    end,
  })
  -- Blizzard_SharedXML/Mainline/SharedUIPanelTemplates.lua:111-117: swaps the border; recorded only.
  Wow.stub("ButtonFrameTemplate_HidePortrait", function(frame)
    frame.portraitHidden = true
  end)
  -- Blizzard_UIParentPanelManager/Shared/UIParentPanelManager.lua:886-901: out of combat a frame
  -- with no panel attribute just hides; in combat (CheckProtectedFunctionsAllowed, :844-850) it
  -- returns first, which a test models by re-stubbing this.
  Wow.stub("HideUIPanel", function(frame)
    frame:Hide()
  end)
  -- Reads Widgets.mouse; Wow.reset empties it.
  Wow.stub("IsMouseButtonDown", function(button)
    return Widgets.mouse[button] == true
  end)
  -- Blizzard_SharedXML/Shared/Slider/MinimalSlider.lua:43: the enum the code reads Labels with.
  Wow.stub("MinimalSliderWithSteppersMixin", { Label = { Left = 1, Right = 2, Top = 3, Min = 4, Max = 5 } })
  Wow.stub("SetItemRef", function(link, text, button, frame)
    table.insert(Wow.itemRefs, { link, text, button, frame })
  end)
  Wow.stub("MenuUtil", newMenuUtil())
  Wow.stub("C_Timer", {
    After = function(delay, fn)
      timerSeq = timerSeq + 1
      table.insert(Wow.timers, { delay = delay, fn = fn, seq = timerSeq })
    end,
  })
  Wow.stub("GetTime", function()
    return Wow.clock.gettime
  end)
  Wow.stub("time", function()
    return Wow.clock.time
  end)
  Wow.stub("date", os.date) -- WoW's global date() is os.date
  Wow.stub("debugprofilestop", function()
    return Wow.clock.profile
  end)
  Wow.stub("issecretvalue", function(value)
    return secrets[value] == true
  end)
  -- As the client: the hook runs after the original, with the same arguments; the original's
  -- results are returned. (table, name, hook), or (name, hook) for a global, which is replaced
  -- with the wrapper as the client does (Wow.stub, so the next reset restores it).
  local function hooked(original, hook)
    return function(...)
      local results = { original(...) }
      hook(...)
      return unpack(results)
    end
  end
  Wow.stub("hooksecurefunc", function(owner, name, hook)
    if type(owner) == "string" then
      Wow.stub(owner, hooked(rawget(_G, owner), name))
      return
    end
    owner[name] = hooked(owner[name], hook)
  end)
  Wow.stub("InCombatLockdown", function()
    return Wow.combat
  end)
  Wow.stub("DEFAULT_CHAT_FRAME", {
    AddMessage = function(_, text)
      table.insert(Wow.chat, text)
    end,
  })
end

-- Build stubs per flavor key; project ids and TOC numbers come from flavor-choices.md.
local PROJECT_IDS = { mainline = 1, classic = 2, tbc = 5, wrath = 11, cata = 14, mists = 19, camelot = 18 }
local FLAVORS = {
  retail = { project = "mainline", toc = 120105 },
  forever = { project = "camelot", toc = 16001 },
  era = { project = "classic", toc = 11509 },
  tbc = { project = "tbc", toc = 20506 },
  wrath = { project = "wrath", toc = 30403 },
  cata = { project = "cata", toc = 40402 },
  mop = { project = "mists", toc = 50504 },
}

function Wow.isFlavor(key)
  return FLAVORS[key] ~= nil
end

-- Wow.flavor("tbc") stubs WOW_PROJECT_* and GetBuildInfo as that client reports them
-- (WOW_PROJECT_CAMELOT exists on Forever only). Call before loading FlavorCompat.
function Wow.flavor(key)
  local flavor = FLAVORS[key]
  assert(flavor, "unknown flavor " .. tostring(key))
  Wow.stub("WOW_PROJECT_MAINLINE", PROJECT_IDS.mainline)
  Wow.stub("WOW_PROJECT_CLASSIC", PROJECT_IDS.classic)
  Wow.stub("WOW_PROJECT_BURNING_CRUSADE_CLASSIC", PROJECT_IDS.tbc)
  Wow.stub("WOW_PROJECT_WRATH_CLASSIC", PROJECT_IDS.wrath)
  Wow.stub("WOW_PROJECT_CATACLYSM_CLASSIC", PROJECT_IDS.cata)
  Wow.stub("WOW_PROJECT_MISTS_CLASSIC", PROJECT_IDS.mists)
  Wow.stub("WOW_PROJECT_CAMELOT", key == "forever" and PROJECT_IDS.camelot or nil)
  Wow.stub("WOW_PROJECT_ID", PROJECT_IDS[flavor.project])
  Wow.stub("GetBuildInfo", function()
    return "0.0.0", "0", "Jan 1 2026", flavor.toc
  end)
end

function Wow.reset()
  for name, record in pairs(saved) do
    rawset(_G, name, record.original)
  end
  saved = {}
  Wow.frames = {}
  Wow.timers = {}
  Wow.chat = {}
  Wow.itemRefs = {}
  Wow.menu = { entries = {} }
  Wow.clock = { gettime = 0, time = 0, profile = 0 }
  Wow.combat = false
  for button in pairs(Widgets.mouse) do
    Widgets.mouse[button] = nil
  end
  installDefaults()
end

Wow.reset()

return Wow
