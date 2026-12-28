local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local SlashFixture = require("tests.helpers.slash_fixture")

local DAY = 24 * 60 * 60
local NOTHING = "Nothing was silenced in the last day."
local HEADER = "Silenced in the last day, newest last:"
local TEXT = "LF enchanter crusader"

-- Fresh modules on Forever, the player Me-Realm, clock times 1000..1009 shown as 14:00..14:09, one
-- date for every day key. Install is left to the test when `bare`.
-- → SilencedLines, printed() (what one Print call wrote, without the addon prefix), db, counted()
-- (today's silenced counter).
local function setup(bare)
  Wow.reset()
  Wow.flavor("forever")
  Wow.clock.time = 1000
  Wow.stub("UnitName", function()
    return "Me"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return "Realm"
  end)
  Wow.stub("date", function(format, at)
    return format == "%H:%M" and "14:0" .. at % 10 or "2026-10-27"
  end)
  Fresh.require("Core.FlavorCompat")
  Fresh.require("Core.PlayerName").Init()
  Fresh.require("Core.ChatPrint")
  local ledger = Fresh.require("Model.Ledger")
  local lines = Fresh.require("Core.SilencedLines")
  local db = { ledger = {}, silenced = {} }
  if not bare then
    ledger.Install(db)
    lines.Install(db)
  end
  local function printed()
    Wow.chat = {}
    lines.Print()
    return SlashFixture.chat()
  end
  local function counted()
    return ledger.Today().silenced
  end
  return lines, printed, db, counted
end

local function testListAndRepeat()
  local lines, printed, db, counted = setup()
  Assert.same(printed(), { NOTHING })

  Wow.clock.time = 1001
  lines.Add("Bob", "LF enchanter 100% crusader")
  Wow.clock.time = 1002
  lines.Add("Ann", "LF enchanter mongoose")
  Wow.clock.time = 1003
  lines.Add("Bob-Realm", "LF enchanter 100% crusader")
  local shown = {
    HEADER,
    "14:02 Ann: LF enchanter mongoose",
    "14:03 Bob: LF enchanter 100% crusader",
  }
  Assert.same(printed(), shown, "a repeat moves to the end with the new time; a percent sign stays")
  Assert.equal(counted(), 2, "a repeat does not count again")
  Assert.same(db.silenced, {
    { at = 1002, sender = "Ann", text = "LF enchanter mongoose" },
    { at = 1003, sender = "Bob", text = "LF enchanter 100% crusader" },
  }, "the rows live in the saved db")

  lines.Add("Ann", TEXT)
  Assert.equal(#printed(), 4, "the same sender with another text is a row of its own")
  lines.Add("Cid", TEXT)
  Assert.equal(#printed(), 5, "the same text from another sender too")
  Assert.equal(counted(), 4)
end

local function testAtMostTwenty()
  local lines, printed, _, counted = setup()
  for n = 1, 25 do
    lines.Add("Cid", "line " .. n)
  end
  local shown = printed()
  Assert.equal(#shown, 21, "header plus 20 rows")
  Assert.equal(string.match(shown[2], "line %d+$"), "line 6", "the oldest go first")
  Assert.equal(string.match(shown[21], "line %d+$"), "line 25")
  Assert.equal(counted(), 25, "a row that made room stays counted")
  lines.Add("Cid", "line 10")
  shown = printed()
  Assert.same({ #shown, string.match(shown[2], "line %d+$"), counted() }, { 21, "line 6", 25 }, "a repeat in a full list drops no other row")

  lines.Add(nil, "x")
  lines.Add("", "x")
  lines.Add("Dan", "")
  lines.Add("Dan", nil)
  Assert.same(printed(), shown, "no sender or no text: nothing added")
  Assert.equal(counted(), 25)
end

-- A row shows for 24 hours. One dated in the future (the clock was set back) goes too.
local function testOneDay()
  local lines, printed, db, counted = setup()
  lines.Add("Bob", TEXT)
  Wow.clock.time = 1000 + DAY
  Assert.same(printed(), { HEADER, "14:00 Bob: " .. TEXT }, "24 hours old")
  Wow.clock.time = 1001 + DAY
  Assert.same(printed(), { NOTHING }, "older")
  Assert.equal(counted(), 1, "its count stays")

  db.silenced[1] = { at = 1000, sender = "Bob", text = TEXT }
  lines.Add("Bob", TEXT)
  Assert.equal(counted(), 2, "a line whose row expired is a new one")
  Assert.equal(#lines.Rows(), 1)

  Wow.clock.time = 1000
  Assert.same(lines.Rows(), {}, "dated in the future")
end

-- `/ca test` lines are listed, never counted. A real line takes over a test row; a test line leaves
-- a real row real.
local function testTestLines()
  local lines, printed, db, counted = setup()
  lines.Add("Bob", TEXT, true)
  Assert.same(printed(), { HEADER, "14:00 Bob: " .. TEXT })
  Assert.same({ db.silenced[1].test, counted() }, { true, 0 })
  lines.Add("Bob", TEXT, true)
  Assert.equal(counted(), 0)
  lines.Add("Bob", TEXT, false)
  Assert.same({ #db.silenced, counted() }, { 1, 1 }, "the first real one counts")
  Assert.equal(db.silenced[1].test, nil)
  lines.Add("Bob", TEXT, true)
  Assert.equal(db.silenced[1].test, nil, "still real")
  lines.Add("Bob", TEXT, false)
  Assert.equal(counted(), 1, "and still a repeat")
end

local function testBeforeInstall()
  local lines, printed = setup(true)
  lines.Add("Bob", TEXT)
  Assert.same(lines.Rows(), {})
  Assert.same(printed(), { NOTHING })
end

return function()
  testListAndRepeat()
  testAtMostTwenty()
  testOneDay()
  testTestLines()
  testBeforeInstall()
  Wow.reset()
end
