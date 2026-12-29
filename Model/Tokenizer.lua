local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

-- Hot path §6.3 steps 2: the cheap intent prefilter, then tokenizing of surviving lines.
-- No table or closure is created per line: results go into the module buffers below,
-- valid until the next Tokenize call, and the string is walked with string.find (never gmatch).
-- Item links (`|Hitem:<id>...|h[Name]|h`) give their ID and normalized name; enchant links
-- (`|Henchant:<spellID>|h[Name]|h`: Classic enchants, and every recipe link on Retail and
-- Forever, named "[Profession: Name]") and spell links (`|Hspell:<spellID>|h[Name]|h`: the same
-- recipe linked as a spell) give their normalized name plus, per link name, the spell ID (linkIDs)
-- and the text after the first colon (linkTails). Link data and link text
-- never become tokens, so a linked "[Thunderbrow Ring]" does not read as "ring". Other link
-- types (battle pets, quests, ...) leave only a count, skippedLinks; other escapes leave nothing behind.
local Tokenizer = {}

local find = string.find
local strLower = string.lower
local byte = string.byte
local sub = string.sub
local concat = table.concat
local tonumber = tonumber
local ipairs = ipairs
local type = type

-- Word characters: ASCII letters and digits, the apostrophe, and every byte >= 128 (UTF-8).
-- Byte ranges, not %w: a class calls the C library's isalnum per byte, which made this search
-- most of Tokenize's cost (§4.4). Lowercase first, since Tokenize reads lowercase text.
local WORD = "[a-z0-9'\128-\255A-Z]+"
local WORD_CAPTURE = "(" .. WORD .. ")" -- find hands back the token: no sub call per token
local SPACES = "^%s*" -- anchored, so BreakBefore reads only the gap between two tokens
local HYPHEN_SPACES = "^%-?%s*" -- always matches: one optional hyphen, then spaces
local AT_GAP = "^%s*@%s*" -- one `@` between optional spaces (AtBefore)
local JOINED_GAP = "^%s*[+:]?%s*" -- always matches (JoinedBefore)
local OR_MORE_GAP = "^%+%s+" -- (OrMoreAfter)
local PLUS_GAP = "^%s*%+%s*" -- (PlusAfter)
local OPEN_GAP = "^[%s+(,.!?:%-&]*" -- always matches (OpenBefore)
local OPEN_SLASH_GAP = "^[%s+(,.!?:%-&]*%s/%s[%s+(,.!?:%-&]*" -- (OpenBefore)
local SIGN = "[&+/]" -- (SignBefore)
local BRACKET_GAP = "^%s*[%(%[]%s*" -- (BracketBefore)
local ITEM_LINK = "^|hitem:(%d+)"
local ENCHANT_LINK = "^|henchant:(%d*)"
local SPELL_LINK = "^|hspell:(%d*)"
local ANY_LINK = "^|h%a+:"
local MAX_TOKENS = 64 -- word tokens kept per line (§6.3 step 2; bounds the §4.4 per-line max)
local HUGE = math.huge

local BYTE_A, BYTE_C, BYTE_H, BYTE_K = 97, 99, 104, 107
local BYTE_N, BYTE_R, BYTE_T, BYTE_BAR = 110, 114, 116, 124
local BYTE_PERCENT, BYTE_HYPHEN, BYTE_DOT, BYTE_SLASH, BYTE_SPACE = 37, 45, 46, 47, 32
-- Escapes that span to a closing code of the same letter: textures, atlases, protected names.
local PAIRED_CLOSER = { [BYTE_T] = "|t", [BYTE_A] = "|a", [BYTE_K] = "|k" }
-- Two-byte escapes: color reset, newline, a literal pipe.
local TWO_BYTE = { [BYTE_R] = true, [BYTE_N] = true, [BYTE_BAR] = true }

local intents = {}
local intentCount = 0

local tokens = {}
local starts = {} -- starts[k]: where token k begins in the line (BreakBefore)
local itemIDs = {}
local linkNames = {}
local linkIDs = {} -- linkIDs[k]: the enchant or spell link's spell ID, or false
local linkItems = {} -- linkItems[k]: the item link's item ID, or false
local linkTails = {} -- linkTails[k]: an enchant or spell link name's words after its first colon, or false
Tokenizer.WORD = WORD -- Index normalizes recipe phrases with the same word class
Tokenizer.tokens = tokens
Tokenizer.itemIDs = itemIDs
Tokenizer.linkNames = linkNames
Tokenizer.linkIDs = linkIDs
Tokenizer.linkItems = linkItems
Tokenizer.linkTails = linkTails
Tokenizer.tokenCount = 0
Tokenizer.itemCount = 0
Tokenizer.linkNameCount = 0
Tokenizer.skippedLinks = 0 -- links that are neither item, enchant nor spell (quest, trade, ...)

-- Per-call state, module-level so the helpers below need no closures.
local count, items, names, skipped = 0, 0, 0, 0
local lastCount, lastItems, lastNames = 0, 0, 0
local linkEnd = nil -- position of the open named link's closing `|h`
local linkFirst = 0 -- first token index of the open named link's text
---@type number|false
local linkID = false -- the open enchant or spell link's spell ID
---@type number|false
local linkItem = false -- the open item link's item ID
local linkColon = nil -- position of the first colon in the open enchant or spell link's text
local line = "" -- the lowercase text of the last Tokenize call (BreakBefore)

-- Parts of the requests that need no intent word (RequestWords): a line without one of these is none.
local requestHints = { "some", "how much", "price", "buying", "searching", "seeking", "lfg", "can you", "can u", "ould you", "ould u", "anybody" }

-- Replaces the intent list (lowercased here, once, so Scan never lowercases a word). The parts of
-- RequestWords' requests come behind it.
function Tokenizer.Configure(intentWords)
  local n = 0
  for _, word in ipairs(intentWords) do
    if type(word) == "string" and word ~= "" then
      n = n + 1
      intents[n] = strLower(word)
    end
  end
  for _, hint in ipairs(requestHints) do
    n = n + 1
    intents[n] = hint
  end
  for k = n + 1, intentCount do
    intents[k] = nil
  end
  intentCount = n
end

-- Lowercases once; the lowercase text when some intent word or request hint occurs in it as a plain substring.
function Tokenizer.Scan(text)
  local lower = strLower(text)
  for k = 1, intentCount do
    if find(lower, intents[k], 1, true) then
      return lower
    end
  end
  return nil
end

-- The open link's words after linkColon ("[Tailoring: Silk Bag]" -> "silk bag"), or false.
local function tail()
  if linkColon then
    for k = linkFirst, count do
      if starts[k] > linkColon then
        return k > linkFirst and concat(tokens, " ", k, count)
      end
    end
  end
  return false
end

-- The named link's text tokens become one normalized link name and leave the token buffer.
local function closeLink(p)
  if count >= linkFirst then
    names = names + 1
    linkNames[names] = concat(tokens, " ", linkFirst, count)
    linkIDs[names], linkItems[names] = linkID, linkItem
    linkTails[names] = tail()
    for k = linkFirst, count do
      tokens[k] = nil
    end
    count = linkFirst - 1
  end
  linkEnd = nil
  return p + 2
end

-- At a `|h`: closes the open named link, opens an item, enchant or spell link, or skips a whole
-- other link.
local function link(s, p)
  if p == linkEnd then
    return closeLink(p)
  end
  if not find(s, ANY_LINK, p) then
    return p + 2
  end
  local dataEnd = find(s, "|h", p + 2, true)
  if not dataEnd then
    return #s + 1
  end
  local textEnd = find(s, "|h", dataEnd + 2, true) or #s + 1
  local _, _, id = find(s, ITEM_LINK, p)
  linkID, linkItem, linkColon = false, false, nil
  if id then
    items = items + 1
    linkItem = tonumber(id) or false
    itemIDs[items] = linkItem
  else
    local _, _, spellID = find(s, ENCHANT_LINK, p)
    if not spellID then
      _, _, spellID = find(s, SPELL_LINK, p)
    end
    if not spellID then
      skipped = skipped + 1
      return textEnd + 2
    end
    linkID = tonumber(spellID) or false
    local colon = find(s, ":", dataEnd + 2, true)
    linkColon = colon and colon < textEnd and colon or nil
  end
  linkEnd = textEnd
  linkFirst = count + 1
  return dataEnd + 2
end

-- Position after the escape sequence starting with the `|` at p; code is the byte after it.
-- Tokenize skips the two-byte escapes itself.
local function escape(s, p, code)
  if code == BYTE_H then
    return link(s, p)
  end
  if code == BYTE_C then
    if byte(s, p + 2) == BYTE_N then -- named color, `|cnIQ4:`
      local colon = find(s, ":", p + 3, true)
      return colon and colon + 1 or p + 3
    end
    return p + 10 -- `|cAARRGGBB`
  end
  local closer = PAIRED_CLOSER[code]
  if closer then
    local close = find(s, closer, p + 2, true)
    return close and close + 2 or #s + 1
  end
  return p + 1
end

-- Clears what the previous line left past this line's counts, then publishes the counts.
local function finish()
  for k = count + 1, lastCount do
    tokens[k], starts[k] = nil, nil
  end
  for k = items + 1, lastItems do
    itemIDs[k] = nil
  end
  for k = names + 1, lastNames do
    linkNames[k], linkIDs[k], linkItems[k], linkTails[k] = nil, nil, nil, nil
  end
  lastCount, lastItems, lastNames = count, items, names
  Tokenizer.tokenCount = count
  Tokenizer.itemCount = items
  Tokenizer.linkNameCount = names
  Tokenizer.skippedLinks = skipped
end

-- Fills the buffers from lowercase text; returns the token count.
function Tokenizer.Tokenize(lower)
  count, items, names, skipped, linkEnd, line = 0, 0, 0, 0, nil, lower
  local afterEnd = #lower + 1
  local i = 1
  local bar = find(lower, "|", 1, true) or afterEnd
  -- The next word match is kept across escapes and searched again only when an escape ran
  -- past its start and no escape starts right at i: a search per escape would rescan the rest
  -- of the line each time (O(n^2) on "||||..."), and escapes back to back ("|r|r...") need none.
  local first, last, word = find(lower, WORD_CAPTURE, 1)
  while true do
    if first and first < i and bar ~= i then
      first, last, word = find(lower, WORD_CAPTURE, i)
    end
    if bar == i or bar < (first or afterEnd) then
      local code = byte(lower, bar + 1)
      if code == BYTE_BAR then -- a run of "||" (literal pipes): one search
        local run = (find(lower, "[^|]", bar) or afterEnd) - bar
        i = bar + run - run % 2 -- an odd last "|" starts the next escape
      elseif TWO_BYTE[code] then -- inline: a line can hold hundreds of "|r"
        i = bar + 2
      else
        i = escape(lower, bar, code)
      end
      bar = find(lower, "|", i, true) or afterEnd
    elseif first and (count < MAX_TOKENS or linkEnd) then -- link text leaves the buffer at its |h
      -- The words before the next escape, without the escape checks above. The loop runs per
      -- token, so it keeps the count and buffers in locals (no upvalue access); linkEnd stays
      -- as it is until the next escape, so the cap is fixed here.
      local n, cap = count, linkEnd and HUGE or MAX_TOKENS
      local tokenBuf, startBuf = tokens, starts
      repeat
        n = n + 1
        tokenBuf[n], startBuf[n] = word, first
        i = last + 1
        first, last, word = find(lower, WORD_CAPTURE, i)
      until not first or first > bar or n >= cap
      count = n
    elseif first and bar < afterEnd then
      i = bar -- full: skip the words up to the next escape, whose links still count
    else
      break
    end
  end
  if linkEnd then
    closeLink(linkEnd)
  end
  finish()
  return count
end

-- Reads token k as word: in the kept line too, since BreakBefore and the functions below count the bytes of the
-- tokens there. Builds a string, so only for the rare misspelled word.
function Tokenizer.Correct(k, word)
  local first, typed = starts[k], tokens[k]
  line = sub(line, 1, first - 1) .. word .. sub(line, first + #typed)
  tokens[k] = word
  for later = k + 1, count do
    starts[later] = starts[later] + #word - #typed
  end
end

-- The last line's tokens joined by one space: every run of non-word characters collapsed, no edge
-- spaces. Built per call, so a line that never asks (most pass no phrase token) pays no copy.
function Tokenizer.Normalized()
  return concat(tokens, " ", 1, count)
end

-- "weaponx3", "bracers5g": takes a count or a price glued to a word off the last line's tokens. It stays in the
-- gap, so BreakBefore still sees it. → whether it did. A line without one makes no string. Not for a long
-- line, which is read a second time after a cut: this bounds the cost. The two searches of the line rule
-- most lines out; "[0-9]g" costs a third of "%dg", as a class is a call into C per byte. "clothx20" stays
-- whole: a stack is the material, and the bare word would ask for cloth armor. misspelled: word -> its right
-- spelling, for a word that nobody could read before the cut ("cloackx2").
local MAX_CUT_TOKENS = 24
local COUNT_TAIL, PRICE_TAIL = "^%a%a%a+()x%d%d?$", "^%a%a%a+()%d%d?%d?g$"
local cutAt, uncut, cutCount = {}, {}, 0 -- cutAt[n]: a token that CutAmounts cut; uncut[n]: what it was

function Tokenizer.CutAmounts(misspelled)
  cutCount = 0
  if count > MAX_CUT_TOKENS or not (find(line, "x[0-9]") or find(line, "[0-9]g")) then
    return false
  end
  for k = 1, count do
    local token = tokens[k]
    local _, _, at = find(token, COUNT_TAIL)
    if not at then
      _, _, at = find(token, PRICE_TAIL)
    end
    local word = at and sub(token, 1, at - 1)
    if word and word ~= "cloth" then
      if misspelled[word] then
        word = misspelled[word]
        Tokenizer.Correct(k, word .. sub(token, at))
      end
      cutCount = cutCount + 1
      cutAt[cutCount], uncut[cutCount] = k, tokens[k]
      tokens[k] = word
    end
  end
  return cutCount > 0
end

-- Puts the counts and prices back that the last CutAmounts took off.
function Tokenizer.RestoreAmounts()
  for n = 1, cutCount do
    tokens[cutAt[n]] = uncut[n]
  end
end

-- §6.4 cue adjacency: whether anything but spaces (punctuation, an escape, a link) sits
-- between tokens k - 1 and k of the last line; never before the first. Asked only for the few
-- tokens an ambiguous word needs, so Tokenize pays one store per token, not a search.
-- hyphenJoins: one hyphen in the gap is no break either ("off-hand", Slang.HandWord).
function Tokenizer.BreakBefore(k, hyphenJoins)
  if k <= 1 or k > count then
    return false
  end
  local gapStart = starts[k - 1] + #tokens[k - 1]
  if gapStart + 1 == starts[k] and byte(line, gapStart) == 32 then
    return false -- one space, the usual gap: no pattern search
  end
  local _, gapEnd = find(line, SPACES, gapStart)
  if hyphenJoins and gapEnd + 1 < starts[k] then
    _, gapEnd = find(line, HYPHEN_SPACES, gapEnd + 1)
  end
  return gapEnd + 1 < starts[k]
end

-- Where the gap before token k of the last line starts: after token k - 1, or at the line start for
-- k = 1. → nil when there is no token k.
local function gapStartOf(k)
  if k < 1 or k > count then
    return nil
  end
  return k == 1 and 1 or starts[k - 1] + #tokens[k - 1]
end

-- City mention "LF ench @SW": whether the only non-space text between token k - 1 (or the line
-- start, for k = 1) and token k of the last line is one `@`.
function Tokenizer.AtBefore(k)
  local gapStart = gapStartOf(k)
  if not gapStart then
    return false
  end
  local _, gapEnd = find(line, AT_GAP, gapStart)
  return gapEnd ~= nil and gapEnd + 1 == starts[k]
end

-- "spell power +30": whether only spaces and at most one "+" or ":" sit between tokens k - 1 and
-- k of the last line, so the two read as one want. Never before the first token.
function Tokenizer.JoinedBefore(k)
  if k <= 1 or k > count then
    return false
  end
  local _, gapEnd = find(line, JOINED_GAP, starts[k - 1] + #tokens[k - 1])
  return gapEnd + 1 == starts[k]
end

-- "16+ sp": whether the gap after token k is one "+" that touches the token, then spaces: "or more" of
-- what follows. Not "16+sp" or "16 + sp".
function Tokenizer.OrMoreAfter(k)
  if k < 1 or k >= count then
    return false
  end
  local _, gapEnd = find(line, OR_MORE_GAP, starts[k] + #tokens[k])
  return gapEnd ~= nil and gapEnd + 1 == starts[k + 1]
end

-- "16+sp", "16 + sp": whether the gap after token k is one "+" and spaces.
function Tokenizer.PlusAfter(k)
  if k < 1 or k >= count then
    return false
  end
  local _, gapEnd = find(line, PLUS_GAP, starts[k] + #tokens[k])
  return gapEnd ~= nil and gapEnd + 1 == starts[k + 1]
end

-- "enchanter (300) looking": whether token k is a number in brackets, with nothing else but spaces up to the
-- tokens around it.
function Tokenizer.BracketedNumber(k)
  local gapStart = gapStartOf(k)
  if not gapStart then
    return false
  end
  local _, last = find(line, "^%s*%(%d+%)%s*", gapStart)
  return last ~= nil and (k == count or last + 1 == starts[k + 1])
end

-- "(+30 sp": whether the gap before token k (from the line start, for k = 1) holds only spaces and
-- + ( , . ! ? : - &, so a number there stands alone, as it does after a "/" with spaces around it
-- ("crusader / 30 sp"). "1/30" and "~30" do not, nor does one after an escape or a link.
function Tokenizer.OpenBefore(k)
  local gapStart = gapStartOf(k)
  if not gapStart then
    return false
  end
  local _, gapEnd = find(line, OPEN_GAP, gapStart)
  if gapEnd + 1 ~= starts[k] and byte(line, gapEnd + 1) == BYTE_SLASH then
    _, gapEnd = find(line, OPEN_SLASH_GAP, gapStart)
  end
  return gapEnd ~= nil and gapEnd + 1 == starts[k]
end

-- "1%": whether a "%" stands right after token k of the last line. Not for the digits after a
-- decimal point: the "1" of "0.1%" is no 1%.
function Tokenizer.PercentAfter(k)
  if k < 1 or k > count then
    return false
  end
  local first = starts[k]
  return byte(line, first + #tokens[k]) == BYTE_PERCENT and byte(line, first - 1) ~= BYTE_DOT
end

-- "looking for work?": whether a question mark follows token k, with nothing but spaces between.
function Tokenizer.QuestionAfter(k)
  return k >= 1 and k <= count and find(line, "^%s*%?", starts[k] + #tokens[k]) ~= nil
end

-- "- 2%": whether a hyphen sits anywhere in the gap before token k (from the line start, for k = 1),
-- so a number there may be a negative one.
function Tokenizer.HyphenBefore(k)
  local gapStart = gapStartOf(k)
  local at = gapStart and find(line, "-", gapStart, true)
  return at ~= nil and at < starts[k]
end

-- "crusader & 2h": the first "&", "+" or "/" in the gap before token k (from the line start, for
-- k = 1). → the sign and whether it touches token k ("+30"); or nil.
function Tokenizer.SignBefore(k)
  local gapStart = gapStartOf(k)
  local at = gapStart and find(line, SIGN, gapStart)
  if not at or at >= starts[k] then
    return nil
  end
  return sub(line, at, at), at + 1 == starts[k]
end

-- Whether only an opening bracket stands before token k: "2h (agility)", "2h [agility]".
function Tokenizer.BracketBefore(k)
  local gapStart = gapStartOf(k)
  if not gapStart then
    return false
  end
  local _, gapEnd = find(line, BRACKET_GAP, gapStart)
  return gapEnd ~= nil and gapEnd + 1 == starts[k]
end

-- "have mats + [link]": whether a sign follows the last token.
function Tokenizer.SignAfterLast()
  return count > 0 and find(line, SIGN, starts[count] + #tokens[count]) ~= nil
end

-- "agi 7+ pst", "[link]+", "+7 agi bracer +": whether some "+" of the line means "or more": it touches what
-- stands before it and ends the thought, or it stands apart as the last character. Not behind a price
-- ("tip 5g+"): endsPrice(k) says whether token k ends one. A "+" between two wants or before a number
-- means something else.
function Tokenizer.MeansOrMore(endsPrice)
  local at = find(line, "+", 1, true)
  while at do
    local isLast = find(line, "^%s*$", at + 1) ~= nil
    local last = at - 1
    while isLast and byte(line, last) == BYTE_SPACE do
      last = last - 1
    end
    if last > 0 and byte(line, last) ~= BYTE_SPACE and (isLast or find(line, "^[%s,.!?)]", at + 1)) then
      local isPrice = false
      for k = 1, count do
        isPrice = isPrice or (starts[k] + #tokens[k] - 1 == last and endsPrice(k))
      end
      if not isPrice then
        return true
      end
    end
    at = find(line, "+", at + 1, true)
  end
  return false
end

-- "-threat": whether a hyphen touches token k but not the token before it, so it reads as a minus.
-- "off-hand" and "gloves - threat" have none.
function Tokenizer.MinusBefore(k)
  if k < 1 or k > count or byte(line, starts[k] - 1) ~= BYTE_HYPHEN then
    return false
  end
  return k == 1 or starts[k - 1] + #tokens[k - 1] < starts[k] - 1
end

ns.Tokenizer = Tokenizer
return Tokenizer
