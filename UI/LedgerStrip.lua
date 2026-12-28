local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Localization = ns.Localization or require("CraftAlert.Core.Localization")
local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local Ledger = ns.Ledger or require("CraftAlert.Model.Ledger")
local SilencedLines = ns.SilencedLines or require("CraftAlert.Core.SilencedLines")
local Theme = ns.Theme or require("CraftAlert.UI.Theme")
local FrameKit = ns.FrameKit or require("CraftAlert.UI.FrameKit")
local Tooltip = ns.Tooltip or require("CraftAlert.UI.Tooltip")

-- Spec §8, plan revision R5a/R5b: the ledger line at the top of the split view (UI/LeadsView.lua
-- builds it, so the leads window and WhisperMessenger's panel share it): today's counters, with
-- `filled` on Retail only (no crafting orders elsewhere) and `silenced` on Forever only, and the
-- last 7 days in its tooltip, on Forever with the last silenced lines under them. Every
-- Ledger.Add repaints the shown strips: a fill fires no leads "change". Hidden in an instance.
local LedgerStrip = {}

local WEEK = 7
local MAX_SILENCED_SHOWN = 10

local strips = {} -- host → the strip last made on it; a rebuilt view replaces its host's strip
local subscribed = false

local SECONDS_PER_DAY = 24 * 60 * 60
local NOON = 12 * 60 * 60
local SEPARATOR = " · "
-- Each counter in its lead dot's colour (UI/LeadText.lua); filled and silenced have no dot.
local COUNTER_COLORS = {
  seen = Theme.COLORS.gold,
  greeted = Theme.COLORS.greeted,
  replied = Theme.COLORS.replied,
  filled = Theme.COLORS.white,
  silenced = Theme.COLORS.white,
}

-- The counters this flavor shows, in order: `filled` on Retail only (no crafting orders
-- elsewhere), `silenced` on Forever only and never as 0. → { { count, word, field } ... }.
local function parts(counters)
  local shown = {
    { counters.seen, Localization.Text("seen"), "seen" },
    { counters.greeted, Localization.Text("greeted"), "greeted" },
    { counters.replied, Localization.Text("replied"), "replied" },
  }
  if FlavorCompat.isRetail then
    shown[#shown + 1] = { counters.filled, Localization.Text("filled"), "filled" }
  end
  if FlavorCompat.isForever and counters.silenced ~= 0 then
    shown[#shown + 1] = { counters.silenced, Localization.Text("silenced"), "silenced" }
  end
  return shown
end

-- "3 seen · 2 filled", each non-zero counter (number and word) in its colour, zeros in the base
-- colour; skipZeros leaves out the zero counters. → the line, or "" when none is left.
local function countsLine(counters, skipZeros)
  local words = {}
  for _, part in ipairs(parts(counters)) do
    local text = Localization.Text("%d %s", part[1], part[2])
    if part[1] ~= 0 then
      local color = COUNTER_COLORS[part[3]]
      words[#words + 1] = FrameKit.ThemeCode(text, color)
    elseif not skipZeros then
      words[#words + 1] = text
    end
  end
  return table.concat(words, SEPARATOR)
end

-- Gold "Today", then every counter.
local function stripLine(counters)
  return FrameKit.ThemeCode(Localization.Text("Today"), Theme.COLORS.gold) .. "  " .. countsLine(counters, false)
end

-- Row `i` (1 = today): "Today", "Yesterday", then "Sun 25 Oct". Stepped from today's noon, as
-- Ledger.LastDays steps its day keys, so the label and the counters name the same day.
local function dayLabel(i, todayNoon)
  if i == 1 then
    return Localization.Text("Today")
  elseif i == 2 then
    return Localization.Text("Yesterday")
  end
  local date = _G["date"]
  local at = todayNoon - (i - 1) * SECONDS_PER_DAY
  -- date("*t").day: MSVC's strftime (WoW on Windows) has no %e or %-d for an unpadded day.
  return Localization.Text("%s %d %s", date("%a", at), date("*t", at).day, date("%b", at))
end

local function todayNoon()
  local current = _G["time"]()
  local clock = _G["date"]("*t", current)
  return current - (clock.hour * 3600 + clock.min * 60 + clock.sec) + NOON
end

-- Forever: the last silenced lines under the week row, newest first, as wide as a lead row's
-- tooltip. A gold AddLine for the title: GameTooltip_SetTitle would clear the rows above.
local function addSilenced(tooltip)
  local rows = FlavorCompat.isForever and SilencedLines.Rows() or {}
  if #rows == 0 then
    return
  end
  local grey = Theme.COLORS.grey
  tooltip:SetMinimumWidth(Theme.LAYOUT.ROW_TIP_WIDTH)
  _G["GameTooltip_AddBlankLineToTooltip"](tooltip)
  tooltip:AddLine(Localization.Text("Silenced, newest first"), _G["NORMAL_FONT_COLOR"]:GetRGB())
  for i = #rows, math.max(1, #rows - MAX_SILENCED_SHOWN + 1), -1 do
    tooltip:AddLine(SilencedLines.RowText(rows[i]), 1, 1, 1, true)
  end
  if #rows > MAX_SILENCED_SHOWN then
    tooltip:AddLine(Localization.Text("/ca silenced lists all %d", #rows), grey[1], grey[2], grey[3])
  end
end

-- Blizzard's tooltip hierarchy: gold title, one unwrapped row per day (today first) with its
-- non-zero counters or a grey "no leads", a blank line, then the gold week line. The counters
-- take the strip's colours over a grey base. Below them, the silenced lines (Forever).
local function showTooltip(strip)
  local tooltip = Tooltip.Get()
  local gold, grey = _G["NORMAL_FONT_COLOR"], Theme.COLORS.grey
  tooltip:SetOwner(strip, "ANCHOR_BOTTOM")
  _G["GameTooltip_SetTitle"](tooltip, Localization.Text("Last 7 days"), gold)
  local noon = todayNoon()
  local week = { seen = 0, greeted = 0, replied = 0, filled = 0, silenced = 0 }
  for i, counters in ipairs(Ledger.LastDays(WEEK)) do
    for field in pairs(week) do
      week[field] = week[field] + counters[field]
    end
    local line = countsLine(counters, true)
    if line == "" then
      line = Localization.Text("no leads")
    end
    tooltip:AddDoubleLine(dayLabel(i, noon), line, 1, 1, 1, grey[1], grey[2], grey[3])
  end
  _G["GameTooltip_AddBlankLineToTooltip"](tooltip)
  local goldR, goldG, goldB = gold:GetRGB()
  tooltip:AddDoubleLine(Localization.Text("Week"), countsLine(week, false), goldR, goldG, goldB, grey[1], grey[2], grey[3])
  addSilenced(tooltip)
  tooltip:Show()
end

-- Re-reads today's counters; hides the strip in an instance. The line is rebuilt only when a
-- counter differs from the ones it shows (`strip.painted`): the text depends on nothing else.
function LedgerStrip.Refresh(strip)
  if FlavorCompat.InInstance() then
    strip:Hide()
    return
  end
  local seen, greeted, replied, filled, silenced = Ledger.TodayCounts()
  local painted = strip.painted
  local leadsSame = painted.seen == seen and painted.greeted == greeted and painted.replied == replied
  if not (leadsSame and painted.filled == filled and painted.silenced == silenced) then
    painted.seen, painted.greeted, painted.replied, painted.filled, painted.silenced = seen, greeted, replied, filled, silenced
    strip.text:SetText(stripLine(painted))
  end
  strip:Show()
end

local function refreshAll()
  for _, strip in pairs(strips) do
    if strip:IsVisible() then
      LedgerStrip.Refresh(strip)
    end
  end
end

-- The strip across the top of `host`, Theme.LAYOUT.LEDGER_HEIGHT tall, a child of `parent` (the
-- view's root, so it hides with the view while the settings show).
function LedgerStrip.New(parent, host)
  local layout = Theme.LAYOUT
  local strip = _G["CreateFrame"]("Frame", nil, parent)
  strip:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
  strip:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, 0)
  strip:SetHeight(layout.LEDGER_HEIGHT)
  strip:EnableMouse(true)
  strip:SetScript("OnEnter", showTooltip)
  strip:SetScript("OnLeave", Tooltip.HideIfOwned)
  strip.text = FrameKit.Text(strip, Theme.FONTS.body, Theme.COLORS.grey)
  -- Both sides, one line (FrameKit.Text turns word wrap off): a narrow host cuts the text short.
  strip.text:SetPoint("LEFT", strip, "LEFT", layout.PADDING, 0)
  strip.text:SetPoint("RIGHT", strip, "RIGHT", -layout.PADDING, 0)
  strip.painted = {} -- the counters the text shows; none yet
  strips[host] = strip
  if not subscribed then
    subscribed = true
    Ledger.OnChange(refreshAll)
  end
  return strip
end

-- The text from PADDING right of `strip.leftEdge`'s right (the strip's own left when unset) to
-- `strip.rightInset` plus `strip.extraInset` before the strip's right. The edge (a frame whose top
-- is the strip's bottom) gives the box's bottom-left and the strip its top-right: the text box is
-- the band, its line centred in it; a LEFT anchor on the edge would take the edge's vertical centre.
local function placeText(strip)
  local padding = Theme.LAYOUT.PADDING
  local edge, right = strip.leftEdge, -((strip.rightInset or padding) + (strip.extraInset or 0))
  strip.text:ClearAllPoints()
  strip.text:SetJustifyV("MIDDLE")
  if edge then
    strip.text:SetPoint("BOTTOMLEFT", edge, "TOPRIGHT", padding, 0)
    strip.text:SetPoint("TOPRIGHT", strip, "TOPRIGHT", right, 0)
  else
    strip.text:SetPoint("LEFT", strip, "LEFT", padding, 0)
    strip.text:SetPoint("RIGHT", strip, "RIGHT", right, 0)
  end
end

-- Ends the strip text `inset` px before the strip's right, clear of a control placed there.
function LedgerStrip.SetRightInset(strip, inset)
  strip.rightInset = inset
  placeText(strip)
end

-- Ends the strip text `extra` px further in than the right inset, clear of a second control placed
-- left of the first (the narrow leads page's "Clear all").
function LedgerStrip.SetExtraInset(strip, extra)
  strip.extraInset = extra
  placeText(strip)
end

-- Starts the strip text right of `frame` (it follows the frame's width), clear of what the host
-- draws down the strip at that frame's right edge. `frame`'s top must be the strip's bottom.
function LedgerStrip.SetLeftEdge(strip, frame)
  strip.leftEdge = frame
  placeText(strip)
end

ns.LedgerStrip = LedgerStrip
return LedgerStrip
