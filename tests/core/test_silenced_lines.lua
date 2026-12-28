local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local SlashFixture = require("tests.helpers.slash_fixture")

-- Fresh modules on Forever, the player Me-Realm, clock times 1000..1009 shown as 14:00..14:09.
-- → SilencedLines, printed() (what one Print call wrote, without the addon prefix).
local function setup()
  Wow.reset()
  Wow.flavor("forever")
  Wow.stub("UnitName", function()
    return "Me"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return "Realm"
  end)
  Wow.stub("date", function(_, at)
    return "14:0" .. at % 10
  end)
  Fresh.require("Core.FlavorCompat")
  Fresh.require("Core.PlayerName").Init()
  Fresh.require("Core.ChatPrint")
  local lines = Fresh.require("Core.SilencedLines")
  return lines, function()
    Wow.chat = {}
    lines.Print()
    return SlashFixture.chat()
  end
end

local function testListAndRepeat()
  local lines, printed = setup()
  Assert.same(printed(), { "Nothing was silenced since login." })

  Wow.clock.time = 1001
  lines.Add("Bob", "LF enchanter 100% crusader")
  Wow.clock.time = 1002
  lines.Add("Ann", "LF enchanter mongoose")
  Wow.clock.time = 1003
  lines.Add("Bob-Realm", "LF enchanter 100% crusader")
  Assert.same(printed(), {
    "Silenced since login, newest last:",
    "14:02 Ann: LF enchanter mongoose",
    "14:03 Bob: LF enchanter 100% crusader",
  }, "a repeat moves to the end with the new time; a percent sign stays")

  lines.Add("Ann", "LF enchanter crusader")
  Assert.equal(#printed(), 4, "the same sender with another text is a row of its own")
  lines.Add("Cid", "LF enchanter crusader")
  Assert.equal(#printed(), 5, "the same text from another sender too")
end

local function testAtMostTwenty()
  local lines, printed = setup()
  for n = 1, 25 do
    lines.Add("Cid", "line " .. n)
  end
  local shown = printed()
  Assert.equal(#shown, 21, "header plus 20 rows")
  Assert.equal(string.match(shown[2], "line %d+$"), "line 6", "the oldest go first")
  Assert.equal(string.match(shown[21], "line %d+$"), "line 25")

  lines.Add(nil, "x")
  lines.Add("", "x")
  lines.Add("Dan", "")
  lines.Add("Dan", nil)
  Assert.same(printed(), shown, "no sender or no text: nothing added")
end

return function()
  testListAndRepeat()
  testAtMostTwenty()
  Wow.reset()
end
