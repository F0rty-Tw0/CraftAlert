-- Worst-case chat lines for the §4.4 per-line max (plan A4), built against a synthetic index
-- (tests/helpers/synthetic_index.lua). Each line targets one step's per-token work.
--   local WorstLines = require("tests.helpers.worst_lines")
--   for _, case in ipairs(WorstLines.cases(index)) do ... case[1] (name), case[2] (line)
local WorstLines = {}

-- prefix, then unit repeated (joined by sep, default " ") while the line fits 255 bytes.
function WorstLines.fill(prefix, unit, sep)
  sep = sep or " "
  local parts, length = { prefix }, #prefix
  while length + #sep + #unit <= 255 do
    parts[#parts + 1] = unit
    length = length + #sep + #unit
  end
  return table.concat(parts, sep)
end

-- Number of typo targets a token of this first byte and length is compared with (§6.2 item
-- 5: length within 1).
local function candidateCount(byLength, length)
  local total = 0
  for targetLength = length - 1, length + 1 do
    for _ in pairs(byLength[targetLength] or {}) do
      total = total + 1
    end
  end
  return total
end

-- Near misses of a target: its last 3 bytes replaced (5-9 letters), or with keepEnds its
-- middle (7-12 letters: first 3 and last 2 bytes kept, so both TypoPass byte filters pass).
local function nearMiss(word, keepEnds)
  local length = #word
  if keepEnds and length >= 7 and length <= 12 then
    return string.sub(word, 1, 3) .. string.rep("q", length - 5) .. string.sub(word, -2)
  elseif not keepEnds and length >= 5 and length <= 9 then
    return string.sub(word, 1, length - 3) .. "qqq"
  end
end

-- A 255-char intent line of near-miss tokens (each 2+ edits from a target with the same first
-- byte and length), densest buckets first, so the typo pass compares as many targets as
-- possible as deep as possible and never matches.
function WorstLines.typo(index, keepEnds)
  local tokens = {}
  for _, byLength in pairs(index.typoBuckets) do
    for targetLength, bucket in pairs(byLength) do
      for word in pairs(bucket) do
        local token = nearMiss(word, keepEnds)
        if token then
          tokens[#tokens + 1] = { token = token, cost = candidateCount(byLength, targetLength) }
        end
      end
    end
  end
  table.sort(tokens, function(a, b)
    if a.cost ~= b.cost then
      return a.cost > b.cost
    end
    return a.token < b.token
  end)
  local parts, length = { "lf" }, 2
  for k = 1, 255 do
    local token = tokens[(k - 1) % #tokens + 1].token
    if length + #token + 1 > 255 then
      break
    end
    parts[#parts + 1] = token
    length = length + #token + 1
  end
  return table.concat(parts, " ")
end

-- "lf" (+ prefix) + every distinct wordIndex word, biggest lists first, up to 255 chars:
-- step 4.4 with the most lists to intersect.
local function allWordsLine(index, prefix)
  local words = {}
  for word, list in pairs(index.wordIndex) do
    words[#words + 1] = { word, #list }
  end
  table.sort(words, function(a, b)
    if a[2] ~= b[2] then
      return a[2] > b[2]
    end
    return a[1] < b[1]
  end)
  local parts = { "lf", prefix }
  local length = #table.concat(parts, " ")
  for _, item in ipairs(words) do
    if length + #item[1] + 1 <= 255 then
      parts[#parts + 1] = item[1]
      length = length + #item[1] + 1
    end
  end
  return table.concat(parts, " ")
end

-- A reviewer's search result (PR 3): many distinct tokens across steps 4.2-4.5.
local SEARCH_LINE = "lf aa int ha ba cloth of ea ca rakufabq na 8x ribicaq ja int rudebabq renedaq rakufabq ea "
  .. "plate enchant of 8x of ca ca int storm green ribagababaq ribagababaq rigadabq da renugababaq "
  .. "ruvadababaq ribagababaq ribagababaq renedaq iron na rupagaq storm"

-- An armor piece and another slot (so the inferred armor word empties the intersection; two
-- pieces would match, and so would a cloak beside one) then 3 typo near misses: the lookup, the append, the empty
-- intersection and the typo pass.
function WorstLines.inferredEmpty(index)
  local misses = string.match(WorstLines.typo(index), "^lf (%S+ %S+ %S+)")
  return "lf belt neck " .. misses
end

WorstLines.UNION = "lf ring neck cloak"

-- 4.2 R4: kind-b short names ("blue iron"), each followed by a slot word of another item.
function WorstLines.shortSlot()
  local units = { "blue iron cloak", "imperial iron ring", "bright iron neck", "storm iron legs" }
  local parts, length = { "lf" }, 2
  local k = 0
  while length + #units[k % #units + 1] + 1 <= 255 do
    local unit = units[k % #units + 1]
    parts[#parts + 1] = unit
    length = length + #unit + 1
    k = k + 1
  end
  return table.concat(parts, " ")
end

-- The enchants of the lookup (index.cannot) that nobody can make on any slot, two words or more.
local function unmakeable(index)
  local names = {}
  for phrase, want in pairs(index.cannot.phrases) do
    if type(want) == "table" and want.any and string.find(phrase, " ", 1, true) then
      names[#names + 1] = phrase
    end
  end
  table.sort(names)
  return names
end

-- 24 words, all explained: three unmakeable enchants, then small talk. The whole check runs and says no.
function WorstLines.cannotMake(index)
  local names = unmakeable(index)
  local line = "lf enchanter " .. names[1] .. " and " .. names[2] .. " or " .. names[3]
  local talk = { "for", "me", "pls", "i", "can", "come", "to", "you", "my", "mats", "tip", "5g", "pst", "asap", "thanks" }
  local _, spaces = string.gsub(line, " ", "")
  return line .. " " .. table.concat(talk, " ", 1, 24 - spaces - 1)
end

-- 24 words again: one unmakeable enchant, then small talk with a sign before every word.
function WorstLines.cannotMakeSigns(index)
  local line = "lf enchanter " .. unmakeable(index)[1]
  local _, spaces = string.gsub(line, " ", "")
  return line .. string.rep("/5g", 24 - spaces - 1)
end

-- → { { name, line }, ... }; index.cannot must be set
function WorstLines.cases(index)
  local fill = WorstLines.fill
  return {
    { "typo", WorstLines.typo(index) },
    { "typo_ends", WorstLines.typo(index, true) }, -- 4.5: past both byte filters
    { "plate", fill("lf", "plate") }, -- 4.4: one big wordIndex list, repeated
    { "enchant", fill("lf", "enchant") }, -- 4.2: 200 records under one first word
    { "chest1x", fill("lf", "chest 1x") }, -- 4.3: slot words without a stat word
    { "enchantchest", fill("lf", "enchant chest") }, -- 4.2: many records of one shape
    { "alldistinct", allWordsLine(index) }, -- 4.4: every distinct wordIndex word
    { "enchantwords", allWordsLine(index, "enchant") }, -- 4.4 narrowed to Enchanting
    { "pipes", fill("lf", "||", "") }, -- step 2: an escape every 2 bytes
    { "pipes509", "lf " .. string.rep("||", 253) }, -- step 2: a 509-byte raw line
    { "resets509", "lf " .. string.rep("|r", 253) }, -- step 2: 253 escapes back to back
    { "join_ca", fill("lf", "ca") }, -- 4.2: a join left side shared by many records
    { "digits", fill("lf", "8") }, -- 4.3: digit-only tokens
    { "a", fill("lf", "a") }, -- the most tokens a line can hold
    { "8x", fill("lf", "8x") }, -- 4.3: digits then letters, no stat word
    { "search", SEARCH_LINE },
    { "bareslot", fill("lf", "belt") }, -- 4.4: a bare slot word, so the armor word is inferred
    { "admit", fill("lf crafter", "head") }, -- 4.4: an ambiguous word counted through its cue word
    -- 4.4: an uncounted ambiguous word repeated, each next to filler words (§6.4 cue adjacency)
    { "legs_for", fill("lf", "legs for") },
    { "fillers", fill("lf", "for my the a some me legs") },
    { "back", fill("lf", "back") }, -- 4.4 only: no companion, no stat + slot word
    { "cue_break", fill("lf crafter.", "head a for my") }, -- punctuation ends the cue's reach
    { "inferred_empty", WorstLines.inferredEmpty(index) }, -- 4.4: lookup, append, empty, typo
    -- 4.4: slot words of different slots, no armor slot (so no armor word): the union
    { "union", WorstLines.UNION },
    -- 4.2 R4: short-name hits (kind b, "blue iron"), each followed by a slot word: the guard runs per hit
    { "short_slot", WorstLines.shortSlot() },
    -- 4.4 R3: a buyer word directly before an ambiguous armor slot word, class known
    { "buyer_legs", fill("wtb", "legs wtb") },
    -- 4.4: "off-hand" repeated, each hand read through Slang.HandWord (BreakBefore with a hyphen)
    { "off_hand", fill("lf", "off-hand") },
    -- no match, then once more without the counts: 24 tokens at most (Tokenizer.CutAmounts)
    { "glued", "lf" .. string.rep(" fishingx2 cloaksx2", 11) .. " headx2" },
    -- a lead for a profession first, then another one or a recipe without the counts: two reads
    { "glued_lead", "lf belt" .. string.rep(" fishingx2 cloaksx2", 8) },
    { "glued_fiery", "lf belt" .. string.rep(" fieryx2 enchantmentx2", 8) },
    -- a recipe first and only a lead without the counts, so three reads: 12 tokens at most
    { "glued_item", "lf blue iron belt" .. string.rep(" imperial ironx2 beltx2", 2) .. " imperial iron" },
    -- the names of two recipes, a lead each time, so three reads: 14 tokens at most
    { "glued_names", "lf blue iron imperial ironx2 for my alt have all mats and tip pst" },
    { "glued_belt", "lf belt" .. string.rep(" cloaksx2 cloaksx2", 8) },
    { "glued_enchanting", "lf belt" .. string.rep(" enchantingx2 bagx2", 8) },
    -- "enchantment" repeated, each read as a crafter's word and as a bag's
    { "enchantment", fill("lf", "enchantment") },
    { "enchantment_bag", fill("lf", "bag for enchantment on") },
    -- step 3: every "need" is asked whether it wants skill points or players
    { "skill_up", fill("a", "need to skill-up") },
    { "raid_roles", fill("a", "need 3 tanks") },
    -- step 3: every "2h" is asked whether it is a time
    { "for_2h", fill("lf", "for 2h") },
    { "hours", fill("lf", "1h 2h") },
    { "for_2h_of", fill("lf", "for 2h of") },
    { "for_2h_with", fill("lf", "on for 2h with some of") },
    -- 4.4 without a match, then with the bags put back (OwnBag): every bag is read twice
    { "trade_bag", fill("lf", "trade bag") },
    { "full_bag", fill("lf one", "my bag is full") },
    { "bank_bag", fill("lf", "bags and bank") },
    { "bag_mats", fill("lf crafter", "i have bag mats") },
    { "bags_need", fill("lf", "my bags are full need 2") },
    -- 4.2: short-name hits, each with a rank word its recipe lacks, or with another profession named
    { "ranks", fill("lf", "superior blue iron") },
    { "rank_reach", fill("lf", "superior for my belt blue iron") },
    { "foreign", fill("lf lw alch jc", "blue iron") },
    -- 4.6: a word set aside, then the customer's own characters, each read back to its "my"
    { "own_character", fill("lf fishing", "my 1 1 bs") },
    -- 4.4: pieces of one armor type, over every list of the type
    { "pieces", "lf plate belt boots gloves helm chest" },
    -- 4.4: one piece and what has no armor type, repeated: the union, whatever the class
    { "beside_piece", fill("lf belt", "cloak bag cape") },
    -- 4.2: "sleeping bag" repeated, each hidden after the names
    { "sleeping_bag", fill("lf", "sleeping bag") },
    -- after step 4: every word explained, three wants, nobody can make them
    { "cannot_make", WorstLines.cannotMake(index) },
    { "cannot_make_signs", WorstLines.cannotMakeSigns(index) },
    -- 4.3 on Forever (EnchantAsk): asks no enchant answers, slots with a stat but no amount, and long
    -- walks over the words between a slot and its amount
    { "asks", fill("lf", "9sp bracer") },
    { "ask_stats", fill("lf", "sp bracer") },
    { "ask_reach", fill("lf", "belt for my") },
    -- step 3 without an intent word (RequestWords), a misspelled word put right, "fiery" repeated,
    -- and slot words behind and before an item's name (no names on Retail: they cost there what plain words do)
    { "someone", fill("a", "someone") },
    { "how_much", fill("a", "how much") },
    -- every offer is read to the end of the line for the words of a customer
    { "someone_want", fill("a", "someone want") },
    { "someone_want_to", fill("a", "can someone want me to do") },
    { "can_you", fill("a", "can you please") },
    -- 4.3: "def" that may be "definitely", a list of slots read back for a make word, "armor" in a list of gear
    { "will_def", fill("lf bracer", "will def") },
    { "slot_list", fill("lf 40 sp weapon", "and cloak") },
    -- 4.3: slot words that only say more about an ask, each looked at when the ask is hidden (EnchantAsk.Hide)
    { "ask_details", fill("lf 40 sp weapon", "1h") },
    -- 4.4: slots that share recipes ("1h off-hand"), counted by word sets, beside an ask
    { "ask_slots", "lf 40 sp weapon sew cloak gloves 1h off-hand ring" },
    { "gear_list", fill("lf", "armor shield helm") },
    { "enchanting_bag", fill("lf", "bag for enchanting i have") },
    { "misspelled", fill("lf", "cloack") },
    { "fiery", fill("lf", "fiery") },
    { "fiery_weapon", fill("lf", "fiery and") },
    { "fiery_count", fill("lf", "2 x fiery") },
    { "item_names", fill("lf", "lionheart helm") },
    { "item_names_of", fill("lf", "helm of valor") },
  }
end

return WorstLines
