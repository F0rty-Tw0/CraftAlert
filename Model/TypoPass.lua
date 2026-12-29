local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local ProfessionWords = ns.ProfessionWords or require("CraftAlert.Model.ProfessionWords")
local StatSlot = ns.StatSlot or require("CraftAlert.Model.StatSlot")
local PhraseMatch = ns.PhraseMatch or require("CraftAlert.Model.PhraseMatch")
local Candidates = ns.MatchCandidates or require("CraftAlert.Model.MatchCandidates")

-- Spec §6.2 item 5 and §6.3 step 4.5: typo targets (typoBuckets, built with the index) and
-- the per-line search. Targets are one-word phrase records and profession words of 5+
-- letters; a token is compared only with targets of its first byte and a length within 1.
-- Allowed distance is 1 for every length (one edit or one neighbour swap). The search is hot
-- path: module-level buffers, no table or closure per line.
local TypoPass = {}

local byte, find = string.byte, string.find
local next = next
local pairs = pairs
local ipairs = ipairs
local type = type
local ProfessionKeyFor = ProfessionWords.KeyFor
local statWords, slangWords = StatSlot.statWords, Slang.wordSet
local BreakBefore = Tokenizer.BreakBefore

local MIN_LETTERS = 5
local MAX_TOKENS = 3 -- bounds the per-line worst case (§4.4)
local OVER = 2 -- distance() result for "more than one edit"

-- Results of the last Run: alias records (step 4.5), each with the rank its recipe must have
-- (PhraseMatch.RankNear, false: none), profession keys with the token that hit
-- each (step 4.6), and the tokens that hit anything, in line order.
TypoPass.records, TypoPass.ranks, TypoPass.recordCount = {}, {}, 0
TypoPass.profs, TypoPass.profTokens, TypoPass.profCount = {}, {}, 0
TypoPass.why, TypoPass.whyCount = {}, 0

local tokenHits, tokenHitCount = {}, 0

-- New index: drop the buffers that hold the old index's records.
function TypoPass.Reset()
  TypoPass.records, TypoPass.ranks, TypoPass.recordCount = {}, {}, 0
  TypoPass.profs, TypoPass.profTokens, TypoPass.profCount = {}, {}, 0
  tokenHits, tokenHitCount = {}, 0
end

local function addTarget(index, word, value)
  local first, length = byte(word, 1), #word
  local byLength = index.typoBuckets[first] or {}
  index.typoBuckets[first] = byLength
  local bucket = byLength[length] or {}
  byLength[length] = bucket
  bucket[word] = value
end

-- Index build: typoBuckets[firstByte][length][word] = record | professionKey. A record wins
-- over a profession word of the same spelling.
function TypoPass.Build(index)
  index.typoBuckets = {}
  for word, key in pairs(index.professionWords) do
    if #word >= MIN_LETTERS then
      addTarget(index, word, key)
    end
  end
  for _, list in pairs(index.nameIndex) do
    for _, record in ipairs(list) do
      if record.wordCount == 1 and #record.phrase >= MIN_LETTERS then
        addTarget(index, record.phrase, record)
      end
    end
  end
end

-- Restricted Damerau-Levenshtein (optimal string alignment) distance of a[i..la] and
-- b[j..lb] when it is 0 or 1, else OVER. Equal leading and trailing bytes are skipped (OSA is
-- the same on reversed strings); what is left is nothing, one edit, a swap ("ab" / "ba") or
-- more than one edit.
local function distance(a, i, la, b, j, lb)
  local gap = (la - i) - (lb - j)
  if gap > 1 or gap < -1 then
    return OVER -- at least |gap| edits
  end
  while i <= la and j <= lb and byte(a, i) == byte(b, j) do
    i, j = i + 1, j + 1
  end
  while la >= i and lb >= j and byte(a, la) == byte(b, lb) do
    la, lb = la - 1, lb - 1
  end
  local n, m = la - i + 1, lb - j + 1
  if n + m <= 1 or (n == 1 and m == 1) then
    return n + m == 0 and 0 or 1 -- equal, one insertion or deletion, or one substitution
  end
  if n == 2 and m == 2 and byte(a, i) == byte(b, lb) and byte(a, la) == byte(b, j) then
    return 1
  end
  return OVER
end
TypoPass.Distance = distance

-- Fills tokenHits with the targets nearest to one token; → their count. Two cheap filters
-- skip distance() for most targets; each fails only when the distance is surely above 1:
--   bytes 2-3 (byte 1 is equal by bucket): one of them is equal, or the one edit is at byte 2
--     (substitution, deletion, insertion or swap); bytes past the end are nil, and nil == nil
--     keeps the filter a necessary condition at word ends;
--   the last two bytes: the same, mirrored (OSA distance is the same on reversed strings).
-- Inline, not a call per target: the call would cost more than the filter.
local function nearest(token, length, byLength)
  local best = OVER
  local t2, t3 = byte(token, 2, 3)
  local tLast2, tLast = byte(token, length - 1, length)
  tokenHitCount = 0
  for targetLength = length - 1, length + 1 do
    local bucket = byLength[targetLength]
    if bucket then
      for word, value in next, bucket do
        local w2, w3 = byte(word, 2, 3)
        if t2 == w2 or t3 == w3 or t3 == w2 or t2 == w3 then
          local wLast2, wLast = byte(word, targetLength - 1, targetLength)
          if tLast == wLast or tLast2 == wLast2 or tLast == wLast2 or tLast2 == wLast then
            -- Same first byte by construction: compare from byte 2.
            local d = distance(token, 2, length, word, 2, targetLength)
            if d < best then
              best, tokenHitCount = d, 0
            end
            if d == best and d < OVER then
              tokenHitCount = tokenHitCount + 1
              tokenHits[tokenHitCount] = value
            end
          end
        end
      end
    end
  end
  return tokenHitCount
end

-- Everyday words one letter away from a recipe's word (Speed, Stats, Skinning). "States" and "stars" are left
-- out, as likely typos of "stats".
local everyday = { spend = true, steed = true, state = true, status = true, starts = true, stays = true, spinning = true }

-- Not an intent, stat, slang, profession or everyday word, and 5+ letters.
local function eligible(index, token, length)
  return length >= MIN_LETTERS
    and not everyday[token]
    and not index.intentSet[token]
    and not statWords[token]
    and not slangWords[token]
    and not index.wordIndex[token]
    and ProfessionKeyFor(token, false) == nil
end

-- "+4 starts on chest", "chest all starts": whether an everyday word at tokens[i] is "stats" after all, by the chest
-- beside it. Not across punctuation, and behind the chest only where the thought ends or a profession, a price or
-- one of behindStats follows: "for chest state your price", "chest starts now". More words may follow "starts" and
-- "stays" (behindStarts), as "chest state mats" asks which mats to bring. "Chest all state" and "chest - all state" are
-- the stats whatever follows. Only the chest, as "spend" beside boots is no "speed".
local statsTypos = { state = true, starts = true, stays = true }
local chestLinks = { to = true, on = true, onto = true, my = true, ["for"] = true, the = true, a = true }
local behindStats = { pls = true, plz = true, please = true, pst = true, have = true, i = true }
local behindStarts = {
  mats = true,
  got = true,
  with = true,
  my = true,
  ["for"] = true,
  tip = true,
  tipping = true,
  asap = true,
  thx = true,
  ty = true,
  price = true,
  your = true,
}
local MAX_LINKS = 3

local function isChestStats(tokens, i, count)
  if not statsTypos[tokens[i]] then
    return false
  end
  local isAll = tokens[i - 1] == "all" and not BreakBefore(i)
  local slot = isAll and i - 2 or i - 1
  if tokens[slot] == "chest" and not BreakBefore(slot + 1, isAll) then
    local after = tokens[i + 1]
    return i == count
      or (isAll and tokens[i] == "state")
      or behindStats[after]
      or (behindStarts[after] and tokens[i] ~= "state")
      or BreakBefore(i + 1)
      or find(after, "^%d+[gs]$") ~= nil
      or ProfessionKeyFor(after, false) ~= nil
  end
  local k = i + 1
  while chestLinks[tokens[k]] and k <= i + MAX_LINKS do
    k = k + 1
  end
  if tokens[k] ~= "chest" then
    return false
  end
  for gap = i + 1, k do
    if BreakBefore(gap) then
      return false
    end
  end
  return true
end

-- Keeps the token's hits; a kind-c alias or a one-word full name only with a companion (§6.2
-- item 1), which the set-aside record is for every other record. The token is a why token
-- when it kept something. i: the token's position, for the two step 4.2 rules a hit must pass
-- too: no other profession named in the line, no rank word its recipe lacks.
local function keep(index, i, token, companion, aside)
  local needsSecondWord, rank = index.needsSecondWord, PhraseMatch.RankNear(i, i) or false
  local records, profs, profTokens = TypoPass.records, TypoPass.profs, TypoPass.profTokens
  local kept = false
  for k = 1, tokenHitCount do
    local value = tokenHits[k]
    if type(value) ~= "table" then
      TypoPass.profCount = TypoPass.profCount + 1
      profs[TypoPass.profCount] = value
      profTokens[TypoPass.profCount] = token
      kept = true
    elseif
      (companion or not needsSecondWord[value] or (aside and value ~= aside) or PhraseMatch.HasOwnSecondWord(value))
      and (not rank or Candidates.HasRank(index.ranksOf, value, rank))
      and not PhraseMatch.IsForeign(value.entries, i, i)
    then
      TypoPass.recordCount = TypoPass.recordCount + 1
      records[TypoPass.recordCount], TypoPass.ranks[TypoPass.recordCount] = value, rank
      kept = true
    end
  end
  if kept then
    TypoPass.whyCount = TypoPass.whyCount + 1
    TypoPass.why[TypoPass.whyCount] = token
  end
end

-- Tries the first MAX_TOKENS eligible tokens of tokens[1..count]; per token only the hits
-- at its smallest distance count. companion: the line has a wordIndex or enchant slot word or
-- a step 4.2 hit, so kind-c aliases and one-word full names count. aside: the lone step 4.2
-- hit the second-word rule set aside, or nil; it counts once a record is kept (§6.2 item 1).
-- Precondition: PhraseMatch.Run ran on this same line (it sets PhraseMatch.dropped and dropRun;
-- a stale dropRun would skip tokens).
-- → the number of records hit.
function TypoPass.Run(index, tokens, count, companion, aside)
  TypoPass.recordCount, TypoPass.profCount, TypoPass.whyCount = 0, 0, 0
  local typoBuckets = index.typoBuckets
  local tried = 0
  local dropped, dropRun = PhraseMatch.dropped, PhraseMatch.dropRun
  -- The last token `eligible` rejected: an ineligible word does not count toward MAX_TOKENS,
  -- so a line repeating one ("enchant enchant ...") would ask for every repeat.
  local ineligible = nil
  for i = 1, count do
    local token = tokens[i]
    local length = #token
    -- User ruling 2026-10-24 (R4): the tokens of a hit step 4.2 dropped are not typo targets,
    -- tested before eligible so such a token does not count toward MAX_TOKENS. The length test
    -- runs first too: most chat words are short, and it saves them the call.
    if length >= MIN_LETTERS and dropped[i] ~= dropRun and token ~= ineligible then
      if eligible(index, token, length) or isChestStats(tokens, i, count) then
        tried = tried + 1
        local byLength = typoBuckets[byte(token, 1)]
        if byLength and nearest(token, length, byLength) > 0 then
          keep(index, i, token, companion, aside)
        end
        if tried == MAX_TOKENS then
          break
        end
      else
        ineligible = token
      end
    end
  end
  -- The set-aside record is never kept above (it needs a companion, and the line has none
  -- else it would not be aside), so it joins once, with its token as why token.
  if aside and TypoPass.recordCount > 0 then
    TypoPass.recordCount, TypoPass.whyCount = TypoPass.recordCount + 1, TypoPass.whyCount + 1
    TypoPass.records[TypoPass.recordCount], TypoPass.ranks[TypoPass.recordCount] = aside, false
    TypoPass.why[TypoPass.whyCount] = aside.phrase
  end
  return TypoPass.recordCount
end

ns.TypoPass = TypoPass
return TypoPass
