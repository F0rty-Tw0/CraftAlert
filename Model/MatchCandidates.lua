local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

-- The candidate entries of one chat line (§6.3 steps 4.1-4.6), their distinct recipes
-- (groups), the profession decision of step 4.4 and the one reused match result. Hot path:
-- no table is created per line. Sets are kept with stamps (entry -> number of the current
-- operation), so nothing needs clearing between lines; Reset drops them on each new index.
local MatchCandidates = {}

local ipairs = ipairs
local HUGE = math.huge

-- The Matcher's result, reused on every call: callers copy what they keep.
local result = { kind = nil, entries = {}, entryCount = 0, group = nil, prof = nil, why = {}, whyCount = 0 }
MatchCandidates.result = result
MatchCandidates.wordWhy = {} -- step 4.4 why tokens, filled by WordGroups (collect, inferArmor)
MatchCandidates.count = 0

local candidates = {}
local count = 0
-- groupCount: nil when the candidates have changed since GroupCount.
local groupFirst, groupCount = {}, nil
local stampOf, groupStamp, profStamp, profCount, profRank = {}, {}, {}, {}, {}
local stamp = 0
local entryCount, whyCount = 0, 0
local lastEntryCount, lastWhyCount = 0, 0

-- New index: drop every buffer that holds the old index's entries (stamps, candidates, the
-- last result), so the old index can be collected, and rank professions by order.
function MatchCandidates.Reset(professionOrder)
  stampOf, groupStamp, profStamp, profCount, profRank = {}, {}, {}, {}, {}
  for i, key in ipairs(professionOrder or {}) do
    profRank[key] = i
  end
  candidates, groupFirst = {}, {}
  count, groupCount = 0, nil
  MatchCandidates.count = 0
  for k = 1, lastEntryCount do
    result.entries[k] = nil
  end
  for k = 1, lastWhyCount do
    result.why[k] = nil
  end
  result.kind, result.group, result.prof = nil, nil, nil
  entryCount, whyCount, lastEntryCount, lastWhyCount = 0, 0, 0, 0
  result.entryCount, result.whyCount = 0, 0
end

local function nextStamp()
  stamp = stamp + 1
  return stamp
end

local function addUnique(entry, current)
  if stampOf[entry] ~= current then
    stampOf[entry] = current
    count = count + 1
    candidates[count] = entry
  end
end

function MatchCandidates.FromList(list)
  local current = nextStamp()
  count = 0
  for k = 1, #list do
    addUnique(list[k], current)
  end
  MatchCandidates.count, groupCount = count, nil
end

-- Whether a recipe's name (key: its group), or one of a phrase record's recipes, has the rank
-- (index.ranksOf, Aliases).
local function hasRank(ranksOf, key, rank)
  local ranks = ranksOf[key]
  return ranks ~= nil and ranks[rank] == true
end
MatchCandidates.HasRank = hasRank

-- Whether an entry stays under the rank word of its hit and the slot word after it (false: none).
-- R4 (slot-words spec): under a slot word, a group without a word set (an enchant, an itemless
-- recipe, an item nobody wears) stays; any other stays when its item has the word, so worn
-- profession gear (an empty set, WordGroups) goes.
local function entryKept(index, entry, slot, rank)
  if rank and not hasRank(index.ranksOf, entry.group, rank) then
    return false
  end
  local words = slot and index.groupWords[entry.group]
  return not words or words[slot] == true
end

-- Whether any entry of a phrase record stays under the slot word and the rank.
function MatchCandidates.AnyKept(index, record, slot, rank)
  local entries = record.entries
  for k = 1, #entries do
    if entryKept(index, entries[k], slot, rank) then
      return true
    end
  end
  return false
end

-- The entries of records[1..n] (phrase records) that stay under slots[r] and ranks[r], each once.
function MatchCandidates.FromRecords(index, records, n, slots, ranks)
  local current = nextStamp()
  count = 0
  for r = 1, n do
    local entries, slot, rank = records[r].entries, slots[r], ranks[r]
    for k = 1, #entries do
      local entry = entries[k] -- addUnique, inline: a few short names stand for a hundred entries
      if stampOf[entry] ~= current and (not (slot or rank) or entryKept(index, entry, slot, rank)) then
        stampOf[entry] = current
        count = count + 1
        candidates[count] = entry
      end
    end
  end
  MatchCandidates.count, groupCount = count, nil
end

-- The entries of lists[1..n], each once (§6.3 step 4.4: slot words of different slots).
function MatchCandidates.FromLists(lists, n)
  local current = nextStamp()
  count = 0
  for l = 1, n do
    local list = lists[l]
    for k = 1, #list do
      local entry = list[k] -- addUnique, inline: a line of five pieces walks a few hundred
      if stampOf[entry] ~= current then
        stampOf[entry] = current
        count = count + 1
        candidates[count] = entry
      end
    end
  end
  MatchCandidates.count, groupCount = count, nil
end

-- The entries of the best enchant: a statSlotIndex list is sorted best first. rank: the best one
-- of that rank. → whether there is one.
function MatchCandidates.FromBest(list, rank, ranksOf)
  local group = nil
  count = 0
  for k = 1, #list do
    local entry = list[k]
    if group == nil and (not rank or hasRank(ranksOf, entry.group, rank)) then
      group = entry.group
    end
    if entry.group == group then
      count = count + 1
      candidates[count] = entry
    end
  end
  MatchCandidates.count, groupCount = count, nil
  return count > 0
end

-- Keeps the candidates whose group has word (groupWords: WordGroups); the same as
-- intersecting with wordIndex[word], since a wordIndex list holds whole groups. soft: when no
-- group has word, keep every candidate (nothing was moved) → false.
function MatchCandidates.KeepWord(groupWords, word, soft)
  local kept = 0
  for k = 1, count do
    local entry = candidates[k]
    local words = groupWords[entry.group]
    if words and words[word] then
      kept = kept + 1
      candidates[kept] = entry
    end
  end
  if kept == 0 and soft then
    return false
  end
  count = kept
  MatchCandidates.count, groupCount = kept, nil
  return true
end

-- Keeps the candidates of profession prof (§6.3 step 4.4: a line naming a profession). soft:
-- when no candidate has prof, keep every candidate (nothing was moved) → false.
function MatchCandidates.KeepProf(prof, soft)
  local kept = 0
  for k = 1, count do
    local entry = candidates[k]
    if entry.prof == prof then
      kept = kept + 1
      candidates[kept] = entry
    end
  end
  if kept == 0 and soft then
    return false
  end
  count = kept
  MatchCandidates.count, groupCount = kept, nil
  return true
end

-- Keeps the candidates whose item is of the armor type and one of pieces[1..n]. When none is, keep
-- every candidate (nothing was moved) → false.
function MatchCandidates.KeepPieces(groupWords, armorType, pieces, n)
  local kept = 0
  for k = 1, count do
    local words, isPiece = groupWords[candidates[k].group], false
    for p = 1, words and words[armorType] and n or 0 do
      isPiece = isPiece or words[pieces[p]] == true
    end
    if isPiece then
      kept = kept + 1
      candidates[kept] = candidates[k]
    end
  end
  if kept == 0 then
    return false
  end
  count = kept
  MatchCandidates.count, groupCount = kept, nil
  return true
end

-- The entries of list whose group's word set is marked (marks[set] == mark, WordGroups).
function MatchCandidates.FromListMarked(list, groupWords, marks, mark)
  local kept = 0
  for k = 1, #list do
    local entry = list[k]
    if marks[groupWords[entry.group]] == mark then
      kept = kept + 1
      candidates[kept] = entry
    end
  end
  count = kept
  MatchCandidates.count, groupCount = kept, nil
end

-- → the number of distinct recipes among the candidates.
function MatchCandidates.GroupCount()
  if groupCount then
    return groupCount
  end
  local current = nextStamp()
  local groups = 0
  local entries, stamps, last = candidates, groupStamp, nil -- locals: a short name can stand for dozens of recipes
  for k = 1, count do
    local entry = entries[k]
    local group = entry.group
    if group ~= last then -- the entries of one recipe mostly stand together
      last = group
      if stamps[group] ~= current then
        stamps[group] = current
        groups = groups + 1
        groupFirst[groups] = entry
      end
    end
  end
  groupCount = groups
  return groups
end

local function pushWhy(token)
  whyCount = whyCount + 1
  result.why[whyCount] = token
end
MatchCandidates.Why = pushWhy

function MatchCandidates.WhyList(list, n)
  local why = result.why
  for k = 1, n do
    why[whyCount + k] = list[k]
  end
  whyCount = whyCount + n
end

local function begin(kind, group, prof, intentToken)
  result.kind, result.group, result.prof = kind, group, prof
  entryCount, whyCount = 0, 0
  pushWhy(intentToken)
end

-- Item match on the candidates (all of one recipe).
function MatchCandidates.Item(intentToken)
  begin("item", candidates[1].group, candidates[1].prof, intentToken)
  for k = 1, count do
    result.entries[k] = candidates[k]
  end
  entryCount = count
end

function MatchCandidates.Profession(intentToken, prof, token)
  begin("profession", nil, prof, intentToken)
  pushWhy(token)
end

-- Step 4.4 tie-break over recipes already counted per profession: of profs[1..n], the one with the
-- most (counts[prof]), then rank (ProfessionList order; nil: the index's). → key or nil.
function MatchCandidates.BestCounted(profs, n, counts, rank)
  local best, bestCount, bestRank = nil, 0, HUGE
  rank = rank or profRank
  for k = 1, n do
    local prof = profs[k]
    local seen, order = counts[prof], rank[prof] or HUGE
    if seen > bestCount or (seen == bestCount and order < bestRank) then
      best, bestCount, bestRank = prof, seen, order
    end
  end
  return best
end

-- The same tie-break over firstOfGroup[1..n] (one entry per distinct recipe).
local countedProfs = {}
local function bestProfession(firstOfGroup, n, rank)
  local current, profs = nextStamp(), 0
  local counts = profCount
  for g = 1, n do
    local prof = firstOfGroup[g].prof
    if prof ~= nil then
      if profStamp[prof] ~= current then
        profStamp[prof], counts[prof], profs = current, 0, profs + 1
        countedProfs[profs] = prof
      end
      counts[prof] = counts[prof] + 1
    end
  end
  return MatchCandidates.BestCounted(countedProfs, profs, profCount, rank)
end
MatchCandidates.BestProfession = bestProfession

-- One recipe → item match; several → profession match (§6.3 step 4.4). Why: the intent
-- token, then list1[1..n1], then list2[1..n2]. noItem: a profession match for one recipe too.
-- → false when no candidate has a profession.
function MatchCandidates.Decide(intentToken, list1, n1, list2, n2, noItem)
  if MatchCandidates.GroupCount() == 1 and not noItem then
    MatchCandidates.Item(intentToken)
  else
    local prof = bestProfession(groupFirst, groupCount, profRank)
    if prof == nil then
      return false
    end
    begin("profession", nil, prof, intentToken)
    local entries, kept = result.entries, 0
    for k = 1, count do
      local entry = candidates[k]
      if entry.prof == prof then
        kept = kept + 1
        entries[kept] = entry
      end
    end
    entryCount = kept
  end
  MatchCandidates.WhyList(list1, n1)
  MatchCandidates.WhyList(list2, n2)
  return true
end

-- Turns the item match just made into a match for its profession: a rank word in the line rules
-- the item out, or the customer wants more than it (WordGroups' pieces). → false when the item has no
-- profession.
function MatchCandidates.Unclaim()
  local entries, prof, kept = result.entries, result.prof, 0
  result.kind, result.group = "profession", nil
  for k = 1, entryCount do
    if entries[k].prof == prof then
      kept = kept + 1
      entries[kept] = entries[k]
    end
  end
  for k = kept + 1, entryCount do
    entries[k] = nil
  end
  entryCount = kept
  return prof ~= nil
end

-- Profession match on every candidate, all of prof, when the caller counted several recipes
-- (WordGroups' union). Why: the intent token, then why[1..n].
function MatchCandidates.DecideProfession(intentToken, prof, why, n)
  begin("profession", nil, prof, intentToken)
  for k = 1, count do
    result.entries[k] = candidates[k]
  end
  entryCount = count
  MatchCandidates.WhyList(why, n)
end

local function copyEntries(list)
  for k = 1, #list do
    result.entries[k] = list[k]
  end
  entryCount = #list
end

-- Decide on one word alone, from its precomputed WordGroups info (same outcome as FromList +
-- Decide on its list). → false when no candidate has a profession.
function MatchCandidates.DecideWord(intentToken, info, why, n)
  local entries = info.entries
  if info.groupCount == 1 then
    begin("item", entries[1].group, entries[1].prof, intentToken)
  elseif info.prof == nil then
    return false
  else
    begin("profession", nil, info.prof, intentToken)
  end
  copyEntries(entries)
  MatchCandidates.WhyList(why, n)
  return true
end

-- Among the keys hit by the first token (tokensOf[k] == tokensOf[1]), the one first in
-- ProfessionList order. → key, token.
function MatchCandidates.FirstByOrder(keys, tokensOf, n)
  local token = tokensOf[1]
  local best, bestRank = keys[1], profRank[keys[1]] or HUGE
  for k = 2, n do
    if tokensOf[k] ~= token then
      break
    end
    local rank = profRank[keys[k]] or HUGE
    if rank < bestRank then
      best, bestRank = keys[k], rank
    end
  end
  return best, token
end

-- Publishes the counts and clears what the previous match left past them.
function MatchCandidates.Finish()
  for k = entryCount + 1, lastEntryCount do
    result.entries[k] = nil
  end
  for k = whyCount + 1, lastWhyCount do
    result.why[k] = nil
  end
  lastEntryCount, lastWhyCount = entryCount, whyCount
  result.entryCount, result.whyCount = entryCount, whyCount
end

ns.MatchCandidates = MatchCandidates
return MatchCandidates
