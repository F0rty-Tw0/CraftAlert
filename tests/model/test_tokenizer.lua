local Assert = require("tests.helpers.assert")
local Fresh = require("tests.helpers.fresh")

local Constants = Fresh.require("Core.Constants")

local function load()
  local Tokenizer = Fresh.require("Model.Tokenizer")
  Tokenizer.Configure(Constants.intentWords)
  return Tokenizer
end

local function tokensOf(Tokenizer, count)
  return { unpack(Tokenizer.tokens, 1, count) }
end

-- §4.4 rule 2: one lowercase, then a plain-substring reject before any tokenizing.
local function testScan()
  local Tokenizer = load()
  Assert.equal(Tokenizer.Scan("LF [Enchant Bracer - Minor Health]"), "lf [enchant bracer - minor health]")
  Assert.equal(Tokenizer.Scan("WTS cheap stuff"), nil)
  -- Plain find: a pattern character in an intent word is literal.
  Tokenizer.Configure({ "+5" })
  Assert.equal(Tokenizer.Scan("need +5 stam"), "need +5 stam")
  Assert.equal(Tokenizer.Scan("need 55 stam"), nil)
  -- "(", "[" and "%" would raise or match something else as a pattern.
  Tokenizer.Configure({ "lf(", "[wtb", "50%" })
  Assert.equal(Tokenizer.Scan("LF( belt"), "lf( belt")
  Assert.equal(Tokenizer.Scan("[WTB belt"), "[wtb belt")
  Assert.equal(Tokenizer.Scan("50% off"), "50% off")
  Assert.equal(Tokenizer.Scan("lf belt"), nil)
  -- The list is replaced, not merged, and lowercased once at configure time.
  Tokenizer.Configure({ "WTS" })
  Assert.equal(Tokenizer.Scan("WTS cheap stuff"), "wts cheap stuff")
  Assert.equal(Tokenizer.Scan("LF belt"), nil)
  -- An empty word would pass every line; no words passes none.
  Tokenizer.Configure({ "" })
  Assert.equal(Tokenizer.Scan("LF belt"), nil)
  Tokenizer.Configure({})
  Assert.equal(Tokenizer.Scan("LF belt"), nil)
end

local function testTypedBrackets()
  local Tokenizer = load()
  local count = Tokenizer.Tokenize(Tokenizer.Scan("LF [Enchant Bracer - Minor Health]"))
  Assert.equal(count, 5)
  Assert.same(tokensOf(Tokenizer, count), { "lf", "enchant", "bracer", "minor", "health" })
  Assert.equal(Tokenizer.Normalized(), "lf enchant bracer minor health")
  Assert.equal(Tokenizer.itemCount, 0)
  Assert.equal(Tokenizer.linkNameCount, 0)
end

-- Review Focus 1: several links, `|cnIQ` and `|cff` colors, bonus IDs, a Retail quality atlas
-- inside the name, and a battle-pet link. Item links give IDs and normalized names in order;
-- link text and link data never become tokens; a pet link leaves nothing behind. A spell link reads
-- like an enchant link: customers link a recipe from the spell too.
local function testLinkShapes()
  local Tokenizer = load()
  local line = "WTB |cnIQ4:|Hitem:19019:0:0:0:0:0:0:0:60:::::2:1234:5678|h[Thunderfury, Blessed Blade]|h|r"
    .. " and |cff1eff00|Hitem:2575::::::::60:::::|h[Red Linen Shirt |A:Professions-ChatIcon-Quality-Tier3:17:17::1|a]|h|r"
    .. " or |cff0070dd|Hbattlepet:1387:25:3:1000:300:300:0x0000000000000000|h[Lil' Ragnaros]|h|r"
    .. " or |cff71d5ff|Hspell:7418|h[Enchant Bracer - Minor Health]|h|r pst"
  local count = Tokenizer.Tokenize(Tokenizer.Scan(line))
  Assert.same(tokensOf(Tokenizer, count), { "wtb", "and", "or", "or", "pst" })
  Assert.equal(Tokenizer.Normalized(), "wtb and or or pst")
  Assert.equal(Tokenizer.itemCount, 2)
  Assert.same({ unpack(Tokenizer.itemIDs, 1, Tokenizer.itemCount) }, { 19019, 2575 })
  Assert.equal(Tokenizer.linkNameCount, 3)
  Assert.same(
    { unpack(Tokenizer.linkNames, 1, Tokenizer.linkNameCount) },
    { "thunderfury blessed blade", "red linen shirt", "enchant bracer minor health" }
  )
  Assert.same({ unpack(Tokenizer.linkIDs, 1, Tokenizer.linkNameCount) }, { false, false, 7418 })
  Assert.same({ unpack(Tokenizer.linkItems, 1, Tokenizer.linkNameCount) }, { 19019, 2575, false })
  Tokenizer.Tokenize("lf |hspell:1|h[a]|h")
  Assert.same({ Tokenizer.linkItems[1], Tokenizer.linkItems[2] }, { false, nil }, "nothing left of the line before")
end

-- §6.3 step 2: an enchant link (Classic/TBC) gives its bracketed name as a link name, no item
-- ID, and its text never becomes tokens; item and enchant link names keep line order.
local function testEnchantLinks()
  local Tokenizer = load()
  local line = "LF |cffffd000|Henchant:33999|h[Enchant Gloves - Major Healing]|h|r and "
    .. "|cff1eff00|Hitem:2575::::::::60:::::|h[Red Linen Shirt]|h|r pls"
  local count = Tokenizer.Tokenize(Tokenizer.Scan(line))
  Assert.same(tokensOf(Tokenizer, count), { "lf", "and", "pls" })
  Assert.same({ unpack(Tokenizer.itemIDs, 1, Tokenizer.itemCount) }, { 2575 })
  Assert.same({ unpack(Tokenizer.linkNames, 1, Tokenizer.linkNameCount) }, { "enchant gloves major healing", "red linen shirt" })
  -- An enchant link cut off before its closing `|h` still closes at the end of the line.
  count = Tokenizer.Tokenize("lf |henchant:7418|h[enchant bracer - minor health]")
  Assert.same(tokensOf(Tokenizer, count), { "lf" })
  Assert.equal(Tokenizer.itemCount, 0)
  Assert.same({ unpack(Tokenizer.linkNames, 1, Tokenizer.linkNameCount) }, { "enchant bracer minor health" })
end

-- Retail and Forever recipe links: `|Henchant:<recipeID>|h[Profession: Name]|h`. The ID and
-- the text after the first colon are kept per link name; item links and colonless names get false.
local function testRecipeLinks()
  local Tokenizer = load()
  local line = "LF |cnIQ4:|Henchant:1228943|h[Midnight Tailoring: Martyr's Gloves]|h|r craftere "
    .. "|Hitem:2575|h[Red: Shirt]|h |Henchant:7418|h[Enchant Bracer - Minor Health]|h"
  local count = Tokenizer.Tokenize(Tokenizer.Scan(line))
  Assert.same(tokensOf(Tokenizer, count), { "lf", "craftere" })
  Assert.same({ unpack(Tokenizer.linkNames, 1, 3) }, { "midnight tailoring martyr's gloves", "red shirt", "enchant bracer minor health" })
  Assert.same({ unpack(Tokenizer.linkIDs, 1, 3) }, { 1228943, false, 7418 })
  Assert.same({ unpack(Tokenizer.linkTails, 1, 3) }, { "martyr's gloves", false, false })
  -- A colon with nothing after it, and the buffers of the longer line cleared.
  Tokenizer.Tokenize("lf |henchant:5|h[tailoring:]|h")
  Assert.equal(Tokenizer.linkNameCount, 1)
  Assert.same({ Tokenizer.linkIDs[1], Tokenizer.linkTails[1], Tokenizer.linkIDs[2], Tokenizer.linkTails[2] }, { 5, false, nil, nil })
end

-- A link with no color code, and a crafted world drop typed next to a link: the typed name stays text.
local function testBareLinkAndText()
  local Tokenizer = load()
  local count = Tokenizer.Tokenize(string.lower("LF LWer |Hitem:18948|h[Barbaric Bracers]|h pattern, also Iron Shield Spike"))
  Assert.same(tokensOf(Tokenizer, count), { "lf", "lwer", "pattern", "also", "iron", "shield", "spike" })
  Assert.same({ unpack(Tokenizer.itemIDs, 1, Tokenizer.itemCount) }, { 18948 })
  Assert.same({ unpack(Tokenizer.linkNames, 1, Tokenizer.linkNameCount) }, { "barbaric bracers" })
end

-- Bytes >= 128 and apostrophes are word characters, so UTF-8 words and realm names stay whole.
local function testNonAscii()
  local Tokenizer = load()
  local count = Tokenizer.Tokenize(string.lower("LF Verzauberer für Brust, ask Zoë-Kel'Thuzad"))
  Assert.same(tokensOf(Tokenizer, count), { "lf", "verzauberer", "für", "brust", "ask", "zoë", "kel'thuzad" })
  Assert.equal(Tokenizer.Normalized(), "lf verzauberer für brust ask zoë kel'thuzad")
end

-- WORD spells its class as byte ranges (a class like %w calls the C library per byte): every
-- byte is a word byte exactly when it is an ASCII letter or digit, the apostrophe or >= 128,
-- uppercase too, since Aliases.Normalize reads names with the same pattern.
local function testWordBytes()
  local Tokenizer = load()
  for b = 0, 255 do
    local isWord = (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or (b >= 48 and b <= 57) or b == 39 or b >= 128
    Assert.equal(string.find(string.char(b), "^" .. Tokenizer.WORD .. "$") ~= nil, isWord, "byte " .. b)
  end
end

-- Escapes that are not links: textures, raw pipes, newlines; digits stay in words.
local function testOtherEscapes()
  local Tokenizer = load()
  local count = Tokenizer.Tokenize(string.lower("LF |TInterface\\Icons\\INV_Misc_Bell_01:0|t +8stam to chest || 1h|nsword"))
  Assert.same(tokensOf(Tokenizer, count), { "lf", "8stam", "to", "chest", "1h", "sword" })
  Assert.equal(Tokenizer.Tokenize("!!! ..."), 0)
  Assert.equal(Tokenizer.Normalized(), "")
  Tokenizer.Tokenize("|qlf a|xb") -- unknown escapes drop only the bar
  Assert.equal(Tokenizer.Normalized(), "qlf a xb")
end

-- No table per line: the same buffers every call, and a shorter line clears the old tail.
local function testBuffersReused()
  local Tokenizer = load()
  local tokens, itemIDs, linkNames = Tokenizer.tokens, Tokenizer.itemIDs, Tokenizer.linkNames
  Tokenizer.Tokenize("lf |hitem:1|h[a b]|h |hitem:2|h[c]|h one two three")
  Assert.equal(Tokenizer.Tokenize("lf belt"), 2)
  Assert.truthy(rawequal(Tokenizer.tokens, tokens))
  Assert.truthy(rawequal(Tokenizer.itemIDs, itemIDs))
  Assert.truthy(rawequal(Tokenizer.linkNames, linkNames))
  Assert.equal(tokens[3], nil)
  Assert.equal(Tokenizer.itemCount, 0)
  Assert.equal(itemIDs[1], nil)
  Assert.equal(Tokenizer.linkNameCount, 0)
  Assert.equal(linkNames[1], nil)
  Assert.equal(Tokenizer.Normalized(), "lf belt")
end

-- Real Forever request shapes (docs/knowledge/trade-requests-forever.md).
local function testRealLines()
  local Tokenizer = load()
  local cases = {
    { "Any Blacksmith 150+?", "any blacksmith 150" },
    { "LF BS w/ Green Iron Hauberk recipe PST", "lf bs w green iron hauberk recipe pst" },
    { "LF Engineer for 9-60 Battery Pack", "lf engineer for 9 60 battery pack" },
    { "225 Enchant have ALL WEAPON and NECK LFW!!! DM if need!!!", "225 enchant have all weapon and neck lfw dm if need" },
  }
  for _, case in ipairs(cases) do
    Tokenizer.Tokenize(string.lower(case[1]))
    Assert.equal(Tokenizer.Normalized(), case[2])
  end
end

-- §6.3 step 2: only the first 64 word tokens are kept; links after them still give their
-- item ID and link name, and the escapes are still walked (no link text leaks as a token).
local function testTokenCap()
  local Tokenizer = load()
  local words = {}
  for k = 1, 70 do
    words[k] = "w" .. k
  end
  local line = table.concat(words, " ") .. " |hitem:7|h[thick belt]|h tail |henchant:9|h[mongoose]|h"
  Assert.equal(Tokenizer.Tokenize(line), 64)
  Assert.equal(Tokenizer.tokens[64], "w64")
  Assert.equal(Tokenizer.tokens[65], nil)
  Assert.equal(Tokenizer.Normalized(), table.concat(words, " ", 1, 64))
  Assert.equal(Tokenizer.itemCount, 1)
  Assert.equal(Tokenizer.itemIDs[1], 7)
  Assert.same({ Tokenizer.linkNames[1], Tokenizer.linkNames[2] }, { "thick belt", "mongoose" })
  Assert.equal(Tokenizer.linkNameCount, 2)
  -- A link inside the first 64 tokens keeps the words after it, up to the cap.
  Assert.equal(Tokenizer.Tokenize("|hitem:7|h[a b c]|h " .. table.concat(words, " ")), 64)
  Assert.equal(Tokenizer.tokens[1], "w1")
end

-- Runs of "||" are literal pipes, skipped whole; an odd last "|" starts the next escape, and
-- escapes back to back leave nothing behind.
local function testPipeRuns()
  local Tokenizer = load()
  Tokenizer.Tokenize("lf ||||word |||cffff0000red|r ok|r|r|rend")
  Assert.equal(Tokenizer.Normalized(), "lf word red ok end")
  Tokenizer.Tokenize("lf " .. string.rep("||", 200) .. "x")
  Assert.equal(Tokenizer.Normalized(), "lf x")
end

-- §6.4 cue adjacency: BreakBefore(k) says a byte other than a space (punctuation, an escape, a
-- link) sits between tokens k - 1 and k of the last line; never for the first token.
local function breaksOf(Tokenizer, count)
  local breaks = {}
  for k = 1, count + 1 do
    breaks[k] = Tokenizer.BreakBefore(k)
  end
  return breaks
end

local function testBreakBefore()
  local Tokenizer = load()
  local count = Tokenizer.Tokenize("lf crafter, hands  down|r best... tip")
  Assert.same(breaksOf(Tokenizer, count), { false, false, true, false, true, true, false })
  count = Tokenizer.Tokenize(", lf crafter |hitem:1|h[a b]|h back")
  Assert.same(tokensOf(Tokenizer, count), { "lf", "crafter", "back" })
  Assert.same(breaksOf(Tokenizer, count), { false, false, true, false }, "past the last token: false")
end

-- City mention R2c: AtBefore(k) says the only non-space text before token k (since token k - 1,
-- or the line start for k = 1) is one `@`; tokenCount is the last line's count.
local function testAtBefore()
  local Tokenizer = load()
  Tokenizer.Tokenize("lf ench @sw")
  Assert.equal(Tokenizer.tokenCount, 3)
  Assert.equal(Tokenizer.AtBefore(3), true, "@sw")
  Assert.equal(Tokenizer.AtBefore(2), false, "plain space gap")
  Assert.equal(Tokenizer.AtBefore(0), false, "before the first token")
  Assert.equal(Tokenizer.AtBefore(4), false, "past the last token")
  Tokenizer.Tokenize("lf ench @ sw")
  Assert.equal(Tokenizer.AtBefore(3), true, "@ sw")
  Tokenizer.Tokenize("@sw lf")
  Assert.equal(Tokenizer.tokenCount, 2, "a shorter line republishes the count")
  Assert.equal(Tokenizer.AtBefore(1), true, "line start")
  Tokenizer.Tokenize(" @ sw lf")
  Assert.equal(Tokenizer.AtBefore(1), true, "spaces around the @ at the line start")
  Tokenizer.Tokenize("lf ench sw")
  Assert.equal(Tokenizer.AtBefore(3), false, "no @")
  Assert.equal(Tokenizer.AtBefore(1), false, "first token, no @")
  Tokenizer.Tokenize("lf ench @@sw")
  Assert.equal(Tokenizer.AtBefore(3), false, "two @")
  Tokenizer.Tokenize("lf ench @, sw")
  Assert.equal(Tokenizer.AtBefore(3), false, "@ and a comma")
  Tokenizer.Tokenize("lf ench ,@sw")
  Assert.equal(Tokenizer.AtBefore(3), false, "a comma and @")
  Tokenizer.Tokenize("")
  Assert.equal(Tokenizer.tokenCount, 0, "empty line")
  Assert.equal(Tokenizer.AtBefore(1), false, "empty line")
end

-- "+30 sp" and "spell power +30" (spec 2026-12-27-cannot-make 7.3): JoinedBefore(k) says only spaces
-- and one "+" or ":" sit between tokens k - 1 and k; OpenBefore(k) says the gap before token k, or
-- the line start for k = 1, holds only spaces and + ( , . ! ? : - &, or a "/" that stands apart.
local function testJoinedAndOpenBefore()
  local Tokenizer = load()
  for _, case in ipairs({
    -- line, token index, joined, open
    { "spell power 30", 3, true, true },
    { "spell power +30", 3, true, true },
    { "spell power: 30", 3, true, true },
    { "spell power, 30", 3, false, true },
    { "spell power ++30", 3, false, true },
    { "spell power (30", 3, false, true },
    { "1/30 sp", 2, false, false },
    { "sp ~30", 2, false, false },
    { "sp |cffffffff30", 2, false, false },
    { "+30 sp", 1, false, true },
    { "~30 sp", 1, false, false },
    { "30 sp", 0, false, false },
    { "crusader & 30", 2, false, true },
    { "crusader &30", 2, false, true },
    { "crusader / 30", 2, false, true },
    { "crusader, / +30", 2, false, true },
    { "crusader /30", 2, false, false },
    { "1/ 30", 2, false, false },
    { "crusader / / 30", 2, false, false },
    { "30 sp", 3, false, false },
  }) do
    Tokenizer.Tokenize(case[1])
    local label = case[1] .. " at " .. case[2]
    Assert.equal(Tokenizer.JoinedBefore(case[2]), case[3], "joined: " .. label)
    Assert.equal(Tokenizer.OpenBefore(case[2]), case[4], "open: " .. label)
  end
end

-- "weaponx3", "bracers5g": CutAmounts takes the glued count or price off the tokens and says whether it did,
-- and RestoreAmounts puts it back.
local function testCutAmounts()
  local Tokenizer = load()
  local misspelled = { cloack = "cloak", iint = "int" }
  for _, case in ipairs({
    { "fiery weaponx3, 4g", true, "fiery weapon 4g" },
    { "bracers5g bagx10", true, "bracers bag" },
    { "gloves140g", true, "gloves" },
    { "fiery weapon x3 5g", false, "fiery weapon x3 5g" },
    { "16sp x2 2x 10g", false, "16sp x2 2x 10g" },
    { "bag16", false, "bag16" },
    { "bagx100", false, "bagx100" },
    { "clothx20 robex2", true, "clothx20 robe" }, -- a stack of cloth is material, no cloth armor
    { "clothx20", false, "clothx20" },
    { "runeclothx20", true, "runecloth" },
    { "bc2g", false, "bc2g" },
    { "lf1m tank2x", false, "lf1m tank2x" },
    { "", false, "" },
    { "cloackx2 5g iint5g", true, "cloak 5g int" }, -- the right spelling, once the count is off
    { string.rep("pls ", 23) .. "bagx2", true, string.rep("pls ", 23) .. "bag" },
    { string.rep("pls ", 24) .. "bagx2", false, string.rep("pls ", 24) .. "bagx2" }, -- a longer line is read once
  }) do
    Tokenizer.Tokenize(case[1])
    local before = Tokenizer.Normalized()
    Assert.equal(Tokenizer.CutAmounts(misspelled), case[2], case[1])
    Assert.equal(Tokenizer.Normalized(), case[3], case[1])
    Tokenizer.RestoreAmounts()
    local restored = before:gsub("cloackx2", "cloakx2"):gsub("iint5g", "int5g")
    Assert.equal(Tokenizer.Normalized(), restored, "restored: " .. case[1])
  end
  Tokenizer.Tokenize("fiery weaponx3 pst")
  Tokenizer.CutAmounts(misspelled)
  Assert.truthy(Tokenizer.BreakBefore(3), "the count still stands between the words")
  Tokenizer.Tokenize("lf cloackx2 back")
  Tokenizer.CutAmounts(misspelled)
  Assert.truthy(Tokenizer.BreakBefore(3), "also behind a corrected word")
  Assert.falsy(Tokenizer.BreakBefore(2))
end

-- "16+ sp": OrMoreAfter(k) says one "+" touches token k and spaces part it from the next one.
local function testOrMoreAfter()
  local Tokenizer = load()
  for _, case in ipairs({
    { "16+ sp", 1, true },
    { "16+  sp", 1, true },
    { "16+sp", 1, false },
    { "16 + sp", 1, false },
    { "16 +sp", 1, false },
    { "16++ sp", 1, false },
    { "16+, sp", 1, false },
    { "16 sp", 1, false },
    { "16+ ", 1, false },
    { "16+ sp", 0, false },
    { "16+ sp", 2, false },
  }) do
    Tokenizer.Tokenize(case[1])
    Assert.equal(Tokenizer.OrMoreAfter(case[2]), case[3], case[1] .. " at " .. case[2])
  end
end

-- "16+sp": PlusAfter(k) says nothing but one "+" and spaces stand between token k and the next one.
local function testPlusAfter()
  local Tokenizer = load()
  for _, case in ipairs({
    { "16+sp", 1, true },
    { "16 + sp", 1, true },
    { "16+ sp", 1, true },
    { "16 +sp", 1, true },
    { "16++sp", 1, false },
    { "16,+sp", 1, false },
    { "16 sp", 1, false },
    { "16:sp", 1, false },
    { "16+", 1, false },
    { "16+sp", 0, false },
    { "16+sp", 2, false },
  }) do
    Tokenizer.Tokenize(case[1])
    Assert.equal(Tokenizer.PlusAfter(case[2]), case[3], case[1] .. " at " .. case[2])
  end
end

-- "enchanter (300) looking": BracketedNumber(k) says token k is a number in brackets, with nothing else but
-- spaces around it.
local function testBracketedNumber()
  local Tokenizer = load()
  for _, case in ipairs({
    { "enchanter (300) looking", 2, true },
    { "enchanter(300)looking", 2, true },
    { "(300) enchanter", 1, true },
    { "enchanter (300)", 2, true },
    { "enchanter (300), looking", 2, false },
    { "enchanter, (300) looking", 2, false },
    { "enchanter 300 looking", 2, false },
    { "enchanter (max) looking", 2, false },
    { "enchanter (300 max) looking", 2, false },
    { "enchanter (300) looking", 1, false },
    { "enchanter (300) looking", 0, false },
    { "enchanter (300) looking", 4, false },
  }) do
    Tokenizer.Tokenize(case[1])
    Assert.equal(Tokenizer.BracketedNumber(case[2]), case[3], case[1] .. " at " .. case[2])
  end
end

-- "looking for work?": whether a question mark follows token k, with nothing but spaces between.
local function testQuestionAfter()
  local Tokenizer = load()
  for _, case in ipairs({
    { "work? need", 1, true },
    { "work ?", 1, true },
    { "work", 1, false },
    { "work! ?", 1, false },
    { "work, need?", 1, false },
    { "work, need?", 2, true },
    { "work?", 0, false },
    { "work?", 2, false },
  }) do
    Tokenizer.Tokenize(case[1])
    Assert.equal(Tokenizer.QuestionAfter(case[2]), case[3], case[1] .. " at " .. case[2])
  end
end

-- "1% crit" (spec 2026-12-27-cannot-make 7.3): PercentAfter(k) says a "%" touches token k. The digits
-- after a decimal point are only the end of a number.
local function testPercentAfter()
  local Tokenizer = load()
  for _, case in ipairs({
    { "1% crit", 1, true },
    { "1% crit", 2, false },
    { "crit 1%", 2, true },
    { "crit +1%", 2, true },
    { "1 % crit", 1, false },
    { "0.1% crit", 1, false },
    { "0.1% crit", 2, false },
    { ".1% crit", 1, false },
    { "1", 1, false },
    { "1%", 0, false },
    { "1%", 2, false },
  }) do
    Tokenizer.Tokenize(case[1])
    Assert.equal(Tokenizer.PercentAfter(case[2]), case[3], case[1] .. " at " .. case[2])
  end
end

-- "-2% threat" (spec 2026-12-27-cannot-make 7.3): HyphenBefore(k) says a hyphen sits in the gap before
-- token k; MinusBefore(k) says it touches token k and not the token before.
local function testHyphenAndMinusBefore()
  local Tokenizer = load()
  for _, case in ipairs({
    -- line, token index, hyphen, minus
    { "-2% threat", 1, true, true },
    { "-2% threat", 2, false, false },
    { "- 2% threat", 1, true, false },
    { "2% threat - cloak", 1, false, false },
    { "threat -2%", 2, true, true },
    { "threat: (-2%", 2, true, true },
    { "threat - +2%", 2, true, false },
    { "2%-threat", 2, true, true },
    { "off-hand", 2, true, false },
    { "gloves - threat", 2, true, false },
    { "gloves threat", 2, false, false },
    { "-2%", 0, false, false },
    { "-2%", 2, false, false },
  }) do
    Tokenizer.Tokenize(case[1])
    local label = case[1] .. " at " .. case[2]
    Assert.equal(Tokenizer.HyphenBefore(case[2]), case[3], "hyphen: " .. label)
    Assert.equal(Tokenizer.MinusBefore(case[2]), case[4], "minus: " .. label)
  end
end

-- "have mats + [link]": a link leaves no token, so a sign before the last one follows the last token.
local function testSignAfterLast()
  local Tokenizer = load()
  local link = "|cff1eff00|hitem:22555::::::::60:::::|h[formula: crusader]|h|r"
  local cases = {
    ["have mats + " .. link] = true,
    ["mats+" .. link] = true,
    ["mats " .. link] = false,
    ["a + b"] = false,
    ["+ " .. link] = false,
  }
  for text, expected in pairs(cases) do
    Tokenizer.Tokenize(text)
    Assert.equal(Tokenizer.SignAfterLast(), expected, text)
  end
end

-- "crusader & 2h" (spec 2026-12-27-cannot-make 7.2): SignBefore(k) gives the first "&", "+" or "/" in
-- the gap before token k, and whether it touches the token.
local function testSignBefore()
  local Tokenizer = load()
  for _, case in ipairs({
    -- line, token index, sign, touches
    { "crusader & 2h", 2, "&", false },
    { "crusader/2h", 2, "/", true },
    { "crusader +2h", 2, "+", true },
    { "crusader, + 2h", 2, "+", false },
    { "crusader / +2h", 2, "/", false },
    { "+30 sp", 1, "+", true },
    { "+30 sp", 2, nil, nil },
    { "crusader 2h & threat", 2, nil, nil },
    { "crusader, 2h", 2, nil, nil },
    { "& 2h", 0, nil, nil },
    { "2h &", 2, nil, nil },
  }) do
    Tokenizer.Tokenize(case[1])
    local label = case[1] .. " at " .. case[2]
    local sign, touches = Tokenizer.SignBefore(case[2])
    Assert.equal(sign, case[3], "sign: " .. label)
    Assert.equal(touches, case[4], "touches: " .. label)
  end
end

-- Links that leave nothing in the buffers are counted, and the next line starts at zero.
local function testSkippedLinks()
  local Tokenizer = load()
  local spell, trade = "|hspell:7418|h[minor health]|h", "|htrade:player-1-1:7411:333|h[enchanting]|h"
  local item, enchant = "|hitem:2575|h[red linen shirt]|h", "|henchant:7418|h[minor health]|h"
  for _, case in ipairs({ { spell, 0 }, { trade, 1 }, { spell .. " " .. trade, 1 }, { item .. " " .. enchant, 0 }, { "crusader |r||", 0 } }) do
    Tokenizer.Tokenize("lf " .. case[1])
    Assert.equal(Tokenizer.skippedLinks, case[2], case[1])
  end
end

local function testMeansOrMore()
  local Tokenizer = load()
  local link = "|cffffd000|henchant:3|h[greater agility]|h|r"
  local function isFive(k)
    return Tokenizer.tokens[k] == "5g"
  end
  for text, expected in pairs({
    ["agi 7+ pst"] = true,
    ["agi 7+"] = true,
    ["agi 7+, pst"] = true,
    ["agi 7 +  "] = true,
    ["agi 7 + pst"] = false,
    ["+7 agi"] = false,
    ["+ 7 agi"] = false,
    ["a+b"] = false,
    ["+"] = false,
    [""] = false,
    ["tip 5g+"] = false,
    ["tip 5g +"] = false,
    ["tip 5g+ agi 7+"] = true,
    [link .. "+ pst"] = true,
    [link .. " +"] = true,
    [link .. " + " .. link] = false,
    [link .. "+" .. link] = false,
    ["tip 5g " .. link .. "+"] = true,
  }) do
    Tokenizer.Tokenize(text)
    Assert.equal(Tokenizer.MeansOrMore(isFive), expected, text)
  end
end

return function()
  testMeansOrMore()
  testJoinedAndOpenBefore()
  testCutAmounts()
  testOrMoreAfter()
  testPlusAfter()
  testBracketedNumber()
  testQuestionAfter()
  testPercentAfter()
  testHyphenAndMinusBefore()
  testSignBefore()
  testSignAfterLast()
  testSkippedLinks()
  testAtBefore()
  testBreakBefore()
  testTokenCap()
  testPipeRuns()
  testScan()
  testTypedBrackets()
  testLinkShapes()
  testEnchantLinks()
  testRecipeLinks()
  testBareLinkAndText()
  testNonAscii()
  testWordBytes()
  testOtherEscapes()
  testBuffersReused()
  testRealLines()
end
