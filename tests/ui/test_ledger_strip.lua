local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local UiFixture = require("tests.helpers.ui_fixture")

-- Spec §8 and plan revision R5a/R5b: one ledger line at the top of the shared split view (the
-- leads window and WhisperMessenger's panel both build it), today's counters with `filled` on
-- Retail only, and a tooltip with the last 7 days. Local noon on 2026-10-27, so the day keys do
-- not depend on the machine's time zone.
local NOON = os.time({ year = 2026, month = 10, day = 27, hour = 12 })
local STRIP_HEIGHT = 20
local GOLD, WHITE = { 1, 0.82, 0 }, { 1, 1, 1 }

-- The fixture with today's and the day before's counters and a view over a bare 830 x 496 host.
-- → ns, the view, db.
local function open(flavor)
  local ns, db = UiFixture.load({
    flavor = flavor,
    db = function(db)
      db.ledger["2026-10-27"] = { seen = 3, greeted = 2, replied = 1, filled = 1, silenced = 0 }
      db.ledger["2026-10-26"] = { seen = 5, greeted = 0, replied = 0, filled = 2, silenced = 0 }
    end,
  })
  Wow.clock.time = NOON
  ns.Ledger.Install(db)
  ns.SilencedLines.Install(db)
  local host = _G["CreateFrame"]("Frame")
  host:SetSize(830, 496)
  local view = ns.LeadsView.New(host, {
    getHeight = function()
      return 496
    end,
    getListWidth = function()
      return 260
    end,
  })
  ns.LeadsView.Refresh(view, ns.Leads.List())
  return ns, view, db
end

-- One line above both panes; the list fits its rows into the height below it.
local function testLayout()
  local ns, view = open()
  local strip, host = view.strip, view.frame:GetParent()
  Assert.equal(strip.parent, view.frame, "a child of the view: hidden with it while the settings show")
  Assert.same(strip.points, { { "TOPLEFT", host, "TOPLEFT", 0, 0 }, { "TOPRIGHT", host, "TOPRIGHT", 0, 0 } })
  Assert.equal(strip:GetHeight(), STRIP_HEIGHT)
  Assert.same(view.listPane.points[1], { "TOPLEFT", host, "TOPLEFT", 0, -STRIP_HEIGHT })
  Assert.equal(strip.text.font, ns.Theme.FONTS.body)
  -- Bound on both sides, one line: a narrow host cuts the text instead of overflowing. It starts
  -- right of the list ("Clear all" holds the band over it).
  local padding = ns.Theme.LAYOUT.PADDING
  Assert.same(strip.text.points, { { "BOTTOMLEFT", view.listPane, "TOPRIGHT", padding, 0 }, { "TOPRIGHT", strip, "TOPRIGHT", -padding, 0 } })
  Assert.equal(strip.text.wordWrap, false)
  -- WhisperMessenger's panel ends the text before its "Settings" link; the left side stays.
  ns.LedgerStrip.SetRightInset(strip, 88)
  Assert.same(strip.text.points, { { "BOTTOMLEFT", view.listPane, "TOPRIGHT", padding, 0 }, { "TOPRIGHT", strip, "TOPRIGHT", -88, 0 } })
  -- A left edge keeps the right inset, and a later right inset keeps the edge.
  local edge = _G["CreateFrame"]("Frame")
  ns.LedgerStrip.SetLeftEdge(strip, edge)
  Assert.same(strip.text.points, { { "BOTTOMLEFT", edge, "TOPRIGHT", padding, 0 }, { "TOPRIGHT", strip, "TOPRIGHT", -88, 0 } })
  Assert.equal(strip.text.justifyV, "MIDDLE", "the line centred in the band-tall box")
  ns.LedgerStrip.SetRightInset(strip, 40)
  Assert.same(strip.text.points, { { "BOTTOMLEFT", edge, "TOPRIGHT", padding, 0 }, { "TOPRIGHT", strip, "TOPRIGHT", -40, 0 } })
  -- (496 - 20 - 2 * 4) / 48 → 9 rows, not the 10 the whole height holds.
  local leads = {}
  for id = 12, 1, -1 do
    leads[#leads + 1] = UiFixture.lead(id)
  end
  ns.LeadsView.Refresh(view, leads)
  local shown = 0
  for _, row in ipairs(view.list.rows) do
    shown = shown + (row:IsShown() and 1 or 0)
  end
  Assert.equal(shown, 9)
end

local SEP = " · "

-- `text` in a Theme colour's code, built here from the colour's values (gold → ffd100).
local function code(color, text)
  return string.format("|cff%02x%02x%02x", color[1] * 255, color[2] * 255, color[3] * 255) .. text .. "|r"
end

-- Today's counters (3/2/1/filled) in the lead dots' colours: gold seen, blue greeted, green
-- replied, white filled.
local function counts(colors, filled)
  return code(colors.gold, "3 seen")
    .. SEP
    .. code(colors.greeted, "2 greeted")
    .. SEP
    .. code(colors.replied, "1 replied")
    .. SEP
    .. code(colors.white, filled .. " filled")
end

-- Gold "Today", each non-zero counter (number and word) in its dot's colour; the opaque grey base
-- colours the dots between and the zeros (a 0.55-alpha base would dim the colour codes too).
local function testTodayLine()
  local ns, view = open()
  local colors = ns.Theme.COLORS
  Assert.equal(view.strip.text:GetText(), "|cffffd100Today|r  " .. counts(colors, 1))
  Assert.same(view.strip.text.textColor, colors.grey)
  local foreverNs, foreverView, foreverDb = open("forever")
  foreverDb.ledger["2026-10-27"] = { seen = 3, greeted = 0, replied = 1, filled = 0, silenced = 0 }
  foreverNs.LedgerStrip.Refresh(foreverView.strip)
  Assert.equal(
    foreverView.strip.text:GetText(),
    "|cffffd100Today|r  " .. code(colors.gold, "3 seen") .. " · 0 greeted · " .. code(colors.replied, "1 replied"),
    "no orders off Retail; a zero stays grey"
  )
end

-- A fill fires no leads "change": the shown strip repaints from the ledger itself.
local function testRepaintsOnAdd()
  local ns, view = open()
  ns.Ledger.Add("filled")
  Assert.equal(view.strip.text:GetText(), "|cffffd100Today|r  " .. counts(ns.Theme.COLORS, 2))
end

-- The line is rebuilt only when a counter changed: a refresh at the same counters leaves it, and
-- a new day (counters back to zero) repaints it.
local function testRepaintsOnlyChangedCounters()
  local ns, view = open()
  local strip = view.strip
  local before = strip.text:GetText()
  strip.text:SetText("kept")
  ns.LedgerStrip.Refresh(strip)
  Assert.equal(strip.text:GetText(), "kept", "same counters: the text is not set again")
  strip.text:SetText(before)
  Wow.clock.time = NOON + 24 * 60 * 60
  ns.LedgerStrip.Refresh(strip)
  Assert.equal(strip.text:GetText(), "|cffffd100Today|r  0 seen · 0 greeted · 0 replied · 0 filled", "a new day")
end

-- WhisperMessenger's panel builds a new view when its host changes: one strip per host repaints,
-- the newest, so the repaint list does not grow with every build.
local function testOneStripPerHost()
  local ns, view = open()
  local host = view.frame:GetParent()
  local rebuilt = ns.LeadsView.New(host, {
    getHeight = function()
      return 496
    end,
    getListWidth = function()
      return 260
    end,
  })
  ns.LeadsView.Refresh(rebuilt, ns.Leads.List())
  local before = view.strip.text:GetText()
  ns.Ledger.Add("filled")
  Assert.equal(rebuilt.strip.text:GetText(), "|cffffd100Today|r  " .. counts(ns.Theme.COLORS, 2))
  Assert.equal(view.strip.text:GetText(), before, "the replaced strip is dropped")
end

-- Gold title, one unwrapped row per day (day left, its non-zero counters right in the strip's
-- colours over a grey base, or a grey "no leads"), a blank line, then the gold week line with
-- every counter, its zeros grey.
local function testTooltip()
  local ns, view = open()
  local strip, tip = view.strip, ns.Tooltip.Get()
  local colors = ns.Theme.COLORS
  local grey = colors.grey
  local none = { "no leads", grey[1], grey[2], grey[3] }
  local function right(text)
    return { text, grey[1], grey[2], grey[3] }
  end
  local week = code(colors.gold, "8 seen") .. SEP .. code(colors.greeted, "2 greeted") .. SEP .. code(colors.replied, "1 replied")
  strip.scripts.OnEnter(strip)
  Assert.same({ tip.owner, tip.shown }, { strip, true })
  Assert.same(tip.lines, {
    "Last 7 days",
    "Today",
    "Yesterday",
    "Sun 25 Oct",
    "Sat 24 Oct",
    "Fri 23 Oct",
    "Thu 22 Oct",
    "Wed 21 Oct",
    " ",
    "Week",
  })
  Assert.same(tip.colors, { GOLD, WHITE, WHITE, WHITE, WHITE, WHITE, WHITE, WHITE, {}, GOLD })
  Assert.same(tip.rights, {
    [2] = right(counts(colors, 1)),
    [3] = right(code(colors.gold, "5 seen") .. SEP .. code(colors.white, "2 filled")),
    [4] = none,
    [5] = none,
    [6] = none,
    [7] = none,
    [8] = none,
    [10] = right(week .. SEP .. code(colors.white, "3 filled")),
  })
  strip.scripts.OnLeave(strip)
  Assert.equal(tip.shown, false)
  local foreverNs, foreverView, foreverDb = open("forever")
  foreverView.strip.scripts.OnEnter(foreverView.strip)
  local foreverTip = foreverNs.Tooltip.Get()
  Assert.equal(foreverTip.rights[3][1], code(colors.gold, "5 seen"), "a day with only fills reads as its seen count off Retail")
  Assert.equal(foreverTip.rights[10][1], week)
  foreverDb.ledger["2026-10-27"] = { seen = 3, greeted = 0, replied = 1, filled = 0, silenced = 0 }
  foreverView.strip.scripts.OnEnter(foreverView.strip)
  Assert.equal(
    foreverTip.rights[10][1],
    code(colors.gold, "8 seen") .. " · 0 greeted · " .. code(colors.replied, "1 replied"),
    "the week keeps its zero counters, grey"
  )
end

-- `count` silenced lines in db.silenced, a minute apart, the newest a minute before noon.
local function silencedRows(db, count)
  for i = 1, count do
    db.silenced[i] = { at = NOON - (count - i + 1) * 60, sender = "Cus" .. i, text = "LF line " .. i }
  end
end

-- Forever only, last, in white, and left out while it is 0. A new silenced line repaints it.
local function testSilencedCounter()
  local ns, view, db = open("forever")
  local colors, strip = ns.Theme.COLORS, view.strip
  local before = "|cffffd100Today|r  "
    .. code(colors.gold, "3 seen")
    .. SEP
    .. code(colors.greeted, "2 greeted")
    .. SEP
    .. code(colors.replied, "1 replied")
  Assert.equal(strip.text:GetText(), before, "not shown at 0")
  ns.SilencedLines.Add("Bob", "LF enchanter crusader")
  Assert.equal(strip.text:GetText(), before .. SEP .. code(colors.white, "1 silenced"))

  db.ledger["2026-10-26"] = { seen = 0, greeted = 0, replied = 0, filled = 0, silenced = 2 }
  strip.scripts.OnEnter(strip)
  local tip = ns.Tooltip.Get()
  Assert.equal(tip.rights[3][1], code(colors.white, "2 silenced"), "a day with silenced lines only")
  Assert.equal(string.match(tip.rights[10][1], "%d+ silenced"), "3 silenced", "the week's sum")

  -- A copied save on another client: neither the counter nor the lines.
  for flavor, line in pairs({ retail = "|cffffd100Today|r  " .. counts(colors, 1), tbc = before }) do
    local otherNs, otherView, otherDb = open(flavor)
    otherDb.ledger["2026-10-27"].silenced = 5
    silencedRows(otherDb, 3)
    otherNs.LedgerStrip.Refresh(otherView.strip)
    Assert.equal(otherView.strip.text:GetText(), line, flavor)
    otherView.strip.scripts.OnEnter(otherView.strip)
    local otherTip = otherNs.Tooltip.Get()
    Assert.equal(#otherTip.lines, 10, flavor)
    Assert.falsy(string.find(otherTip.rights[2][1], "silenced", 1, true), flavor)
  end
end

-- The last silenced lines under the week row, newest first, at most 10, wrapped at a lead row's
-- tooltip width.
local function testSilencedLines()
  local ns, view, db = open("forever")
  local strip, tip = view.strip, ns.Tooltip.Get()
  strip.scripts.OnEnter(strip)
  Assert.same({ #tip.lines, tip.minWidth }, { 10, nil }, "no lines: the tooltip as before")

  silencedRows(db, 3)
  local link, percent = "50% off |cffffffff|Hitem:1|h[Item 1]|h|r", "%s %d"
  db.silenced[2].text, db.silenced[3].text = link, percent
  strip.scripts.OnEnter(strip)
  Assert.same({ unpack(tip.lines, 11) }, {
    " ",
    "Silenced, newest first",
    "11:59 Cus3: " .. percent,
    "11:58 Cus2: " .. link,
    "11:57 Cus1: LF line 1",
  })
  Assert.same({ unpack(tip.colors, 12) }, { GOLD, WHITE, WHITE, WHITE })
  Assert.same({ tip.wraps[13], tip.wraps[14], tip.wraps[15] }, { true, true, true })
  Assert.equal(tip.minWidth, ns.Theme.LAYOUT.ROW_TIP_WIDTH)

  silencedRows(db, 10)
  strip.scripts.OnEnter(strip)
  Assert.equal(#tip.lines, 22, "ten fit without a further line")
  silencedRows(db, 14)
  strip.scripts.OnEnter(strip)
  Assert.equal(#tip.lines, 23)
  Assert.same({ tip.lines[13], tip.lines[22] }, { "11:59 Cus14: LF line 14", "11:50 Cus5: LF line 5" })
  Assert.equal(tip.lines[23], "/ca silenced lists all 14")
  local grey = ns.Theme.COLORS.grey
  Assert.same(tip.colors[23], { grey[1], grey[2], grey[3] })
end

-- Nothing shows in an instance (WhisperMessenger's panel stays open there, with no leads).
local function testHiddenInInstance()
  local ns, view = open()
  Wow.stub("IsInInstance", function()
    return true, "party"
  end)
  ns.LeadsView.Refresh(view, {})
  Assert.equal(view.strip:IsShown(), false)
  Wow.stub("IsInInstance", nil)
  ns.LeadsView.Refresh(view, {})
  Assert.equal(view.strip:IsShown(), true)
end

return function()
  testLayout()
  testTodayLine()
  testRepaintsOnAdd()
  testRepaintsOnlyChangedCounters()
  testOneStripPerHost()
  testTooltip()
  testSilencedCounter()
  testSilencedLines()
  testHiddenInInstance()
  Wow.reset()
end
