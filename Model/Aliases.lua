local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Constants = ns.Constants or require("CraftAlert.Core.Constants")
local Slicer = ns.Slicer or require("CraftAlert.Core.Slicer")
local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local ProfessionWords = ns.ProfessionWords or require("CraftAlert.Model.ProfessionWords")
local StatSlot = ns.StatSlot or require("CraftAlert.Model.StatSlot")
local PhraseMatch = ns.PhraseMatch or require("CraftAlert.Model.PhraseMatch")

-- Spec §6.2 "Short names, typos and stat + slot": the phrase records behind nameIndex and the
-- structures built from them (phraseSet, needsSecondWord, joinIndex; PhraseMatch files each
-- record by shape, StatSlot fills statSlotIndex, and TypoPass builds typoBuckets from the same
-- records).
-- Runs inside Index.Build only, never per chat line, so it may allocate freely.
local Aliases = {}

local pairs = pairs
local ipairs = ipairs
local find = string.find
local sub = string.sub
local gmatch = string.gmatch
local concat = table.concat
local sort = table.sort

local MIN_UNIQUE_LETTERS = 5 -- kind c words
local MIN_JOIN_LETTERS = 6
local MIN_SPLIT_SIDE = 2
local everydayEnchants, rankWords = Constants.everydayEnchants, Constants.rankWords

-- "enchant bracer - minor health" -> "enchant bracer minor health", { words }; the form
-- Tokenizer.Normalized() uses. nil for a name without word characters.
function Aliases.Normalize(name)
  local words = {}
  for word in gmatch(name, Tokenizer.WORD) do
    words[#words + 1] = word
  end
  if #words == 0 then
    return nil
  end
  return concat(words, " "), words
end

local function addAll(set, list)
  for _, word in ipairs(list) do
    set[word] = true
  end
end

-- §6.2 item 2: words that cannot make an alias on their own.
local function guardSet(index)
  local guard = { weapon = true }
  addAll(guard, Constants.aliasStopWords)
  for word in pairs(Slang.wordSet) do
    guard[word] = true
  end
  for word in pairs(StatSlot.statWords) do
    guard[word] = true
  end
  for _, entry in ipairs(ProfessionWords.entries) do
    addAll(guard, entry.words)
  end
  for _, set in ipairs({ index.intentSet, index.blockerSet }) do
    for word in pairs(set) do
      guard[word] = true
    end
  end
  return guard
end

-- word -> the one group whose names hold it, or false when several do (kind c).
local function uniqueWords(parsed, names, pause)
  local owner = {}
  for _, item in ipairs(names) do
    pause()
    local info = parsed[item.name]
    if info and not item.pending then
      for _, word in ipairs(info.words) do
        local seen = owner[word]
        if seen == nil then
          owner[word] = item.entry.group
        elseif seen ~= item.entry.group then
          owner[word] = false
        end
      end
    end
  end
  return owner
end

local function guarded(guard, words, first, last)
  for k = first, last do
    if not guard[words[k]] then
      return false
    end
  end
  return true
end

-- What customers call any piece ("plate armor and helm"), so no short name by itself. "Major armor" is one.
local pieceWords = { armor = true, armour = true }

-- Appends words[first..last] to list as (phrase, first word, word count, kind c) when it is a
-- new, unguarded alias. A rank word names no recipe by itself ("Advanced Mining" is no "advanced").
local function addAlias(list, seen, guard, words, first, last, kindC)
  local word = first == last and words[first]
  if guarded(guard, words, first, last) or (word and (rankWords[word] or pieceWords[word])) then
    return
  end
  local phrase = first == last and words[first] or concat(words, " ", first, last)
  if not seen[phrase] then
    seen[phrase] = true
    local n = #list
    list[n + 1], list[n + 2], list[n + 3], list[n + 4] = phrase, words[first], last - first + 1, kindC
  end
end

-- "fiery weapon" -> "fiery wep", "fiery weapons": chat shortens the last word of a short name, or asks for several.
local WEAPON_SHORTS = { "wep", "weap", "wpn", "weapons", "weps", "weaps" }

local function addWeaponShorts(list, seen, guard, before)
  for _, short in ipairs(WEAPON_SHORTS) do
    addAlias(list, seen, guard, { before, short }, 1, 2, false)
  end
end

-- "Mighty spell power" -> "mighty sp" and "mighty spellpower", and the same from "major spellpower". Not without a
-- word before it: "sp" alone names no enchant.
local POWER_WORDS = { { "sp" }, { "spellpower" }, { "spell", "power" } }

local function addPowerWords(list, seen, guard, suffix)
  local n = #suffix
  local before = (suffix[n] == "spellpower" and n - 1) or (suffix[n] == "power" and suffix[n - 1] == "spell" and n - 2) or 0
  for _, spelling in ipairs(before > 0 and POWER_WORDS or {}) do
    local words = {}
    for k = 1, before do
      words[k] = suffix[k]
    end
    for _, word in ipairs(spelling) do
      words[#words + 1] = word
    end
    addAlias(list, seen, guard, words, 1, #words, false)
  end
end

-- → alias quads of one recipe name (kinds a, b, c), guarded and without the full name; a
-- phrase of two kinds is listed once, as the first.
local function aliasesOf(name, info, group, owner, guard)
  local list, seen, words = {}, { [info.phrase] = true }, info.words
  local dash = find(name, " - ", 1, true)
  if dash then
    local _, suffix = Aliases.Normalize(sub(name, dash + 3))
    if suffix then
      addAlias(list, seen, guard, suffix, 1, #suffix, #suffix == 1 and everydayEnchants[suffix[1]] ~= nil) -- kind a
      addPowerWords(list, seen, guard, suffix)
    end
  end
  local n = #words
  if n > 2 then -- kind b: the first two and the last two words (a 2-word name is its full name)
    addAlias(list, seen, guard, words, 1, 2, false)
    addAlias(list, seen, guard, words, n - 1, n, false)
    if words[n] == "weapon" then
      addWeaponShorts(list, seen, guard, words[n - 1])
    end
  end
  for k, word in ipairs(words) do -- kind c
    if #word >= MIN_UNIQUE_LETTERS and owner[word] == group then
      addAlias(list, seen, guard, words, k, k, true)
    end
  end
  return list
end

local function addEntry(record, entry)
  local entries = record.entries
  if entries[#entries] ~= entry then
    entries[#entries + 1] = entry
  end
end

-- One record per phrase; a phrase that is some recipe's full name is a full record.
local function recordFor(index, records, phrase, firstWord, wordCount, full)
  local record = records[phrase]
  if record == nil then
    record = { phrase = phrase, entries = {}, full = false, wordCount = wordCount }
    records[phrase] = record
    local list = index.nameIndex[firstWord] or {}
    index.nameIndex[firstWord] = list
    list[#list + 1] = record
    PhraseMatch.Add(index, record, firstWord)
  end
  if full and not record.full then
    record.full = true
    index.phraseSet[phrase] = record
  end
  return record
end

local function shorterPhrase(a, b)
  if #a.phrase ~= #b.phrase then
    return #a.phrase < #b.phrase
  end
  return a.phrase < b.phrase
end

-- §6.2 item 3: every one-word record of 6+ letters, split with 2+ letters on each side.
-- joinIndex[left] = the record, or a list of the records (shortest phrase first), whose phrase
-- starts with left (the Matcher checks the right side's bytes): no table and no string per
-- right side.
local function addJoins(index, records, pause)
  local joinIndex = index.joinIndex
  for phrase, record in pairs(records) do
    pause()
    local length = #phrase
    if record.wordCount == 1 and length >= MIN_JOIN_LETTERS then
      for split = MIN_SPLIT_SIDE, length - MIN_SPLIT_SIDE do
        local left = sub(phrase, 1, split)
        local found = joinIndex[left]
        if found == nil then
          joinIndex[left] = record
        elseif found.phrase then
          joinIndex[left] = { found, record }
        else
          found[#found + 1] = record
        end
      end
    end
  end
  for _, found in pairs(joinIndex) do
    if not found.phrase then
      sort(found, shorterPhrase)
    end
    pause()
  end
end

-- Records and itemIndex lists that hold the same entries in the same order share one list:
-- most aliases list exactly their recipe's entries, so this saves a table per alias (§4.4
-- index memory). A list is compared with the first list seen that starts with the same entry
-- (no key strings: the build budget is tight). Every list is read-only once the index is built.
local function sameEntries(a, b)
  if #a ~= #b then
    return false
  end
  for k = 2, #a do
    if a[k] ~= b[k] then
      return false
    end
  end
  return true
end

-- byFirst is a parameter: a LuaJIT trace keeps a called closure, so its upvalues, alive.
local function canonical(byFirst, list)
  local found = byFirst[list[1]]
  if found == nil then
    byFirst[list[1]] = list
    return list
  end
  return sameEntries(found, list) and found or list
end

local function shareEntryLists(index, records, pause)
  local byFirst, itemIndex = {}, index.itemIndex
  for itemID, list in pairs(itemIndex) do
    itemIndex[itemID] = canonical(byFirst, list)
    pause()
  end
  for _, record in pairs(records) do
    record.entries = canonical(byFirst, record.entries)
    pause()
  end
end

-- needsSecondWord[record] = true: one token matching the record counts only beside a second
-- word in the line (§6.2 item 1, user rulings 2026-10-20). Holds one-word full names, and
-- aliases that every name made as kind c (or as an everyday enchant word, aliasesOf). A set, not
-- a record field: a fifth field would double the hash part of each such record.
local function markKind(needsSecondWord, notKindC, record, isKindC)
  if not isKindC then
    needsSecondWord[record], notKindC[record] = nil, true
  elseif not notKindC[record] then
    needsSecondWord[record] = true
  end
end

-- The blocked names (of known recipes the player does not listen to) that no indexed recipe has,
-- as { phrase, words, entries }. Each is put in fullNames: a full name beats another recipe's
-- alias, whether the player listens to it or not. Aliases.Build adds to entries the live recipes
-- that have the name as an alias.
local function parseBlocked(blocked, fullNames, pause)
  local list = {}
  for _, name in ipairs(blocked) do
    pause()
    local phrase, words = Aliases.Normalize(name)
    if phrase and not fullNames[phrase] then
      local info = { phrase = phrase, words = words, entries = {} }
      fullNames[phrase] = info
      list[#list + 1] = info
    end
  end
  return list
end

-- Whether some words in a row are the phrase of a record.
local function holdsRecord(index, records, words)
  for first, word in ipairs(words) do
    if index.phraseIds[word] then -- most words start no phrase, so few strings are joined
      for last = first, #words do
        if records[concat(words, " ", first, last)] then
          return true
        end
      end
    end
  end
  return false
end

local function fileBlocked(index, info, phrase)
  local record = { phrase = phrase, wordCount = #info.words, blocked = true }
  if info.entries[1] then
    record.entries = info.entries
    index.needsSecondWord[record] = index.needsSecondWord[info]
  end
  PhraseMatch.Add(index, record, info.words[1])
end

-- Files the blocked names that hold a live phrase, so PhraseMatch hides that phrase where a line
-- writes the whole name ("white linen" in "White Linen Shirt"), and those that are a live recipe's
-- alias ("Philosopher's Stone" of Primal Philosopher's Stone): their record keeps that recipe's
-- entries, for a profession lead (Matcher's matchBlockedAlias). The others can hide nothing and cost no index
-- memory. A blocked record is in no other structure: it never matches, joins or takes a typo. A
-- name that ends in a slot, weapon or bag word is filed in the plural too ("WTB 2 runecloth bags"):
-- those plurals are words (Slang), so they would complete a one-word alias inside the name.
local function addBlocked(index, records, list, pause)
  for _, info in ipairs(list) do
    pause()
    local words = info.words
    if info.entries[1] or holdsRecord(index, records, words) then
      fileBlocked(index, info, info.phrase)
      local plural = info.phrase .. "s"
      if Slang.wordSet[words[#words] .. "s"] and not records[plural] then
        fileBlocked(index, info, plural)
      end
    end
    index.needsSecondWord[info] = nil
  end
end

-- One shared set per rank: hardly any name holds two rank words.
local ONE_RANK = {}
for _, rank in pairs(rankWords) do
  ONE_RANK[rank] = { [rank] = true }
end

-- index.ranksOf[key] = { rank = true, ... }: the ranks in the names of a group, or of a record's
-- recipes (so a repeated short name of many recipes costs no walk); none, no set.
local function addRanks(ranksOf, key, words)
  for _, word in ipairs(words) do
    local rank, known = rankWords[word], ranksOf[key]
    if rank and known == nil then
      ranksOf[key] = ONE_RANK[rank]
    elseif rank and not known[rank] then
      local both = { [rank] = true }
      for other in pairs(known) do
        both[other] = true
      end
      ranksOf[key] = both
    end
  end
end

-- names = { { name = lowercase recipe name, entry = entry, pending = true|nil }, ... } in
-- build order. Fills index.nameIndex, phraseSet, recipeRecords, needsSecondWord, ranksOf, phraseIds,
-- phraseKeys, phraseWordRange, joinIndex, statSlotIndex and enchantSlotWords; intentSet and blockerSet
-- must already be set. pause (optional) runs inside the long loops: Index's sliced build yields
-- there, so it is never called from a sort comparator. blocked (optional) = the lowercase names of
-- known recipes left out of names (muted or unbound).
function Aliases.Build(index, names, pause, blocked)
  pause = pause or Slicer.NoPause
  index.phraseSet, index.recipeRecords, index.needsSecondWord, index.joinIndex = {}, {}, {}, {}
  index.ranksOf = {}
  local notKindC = {}
  PhraseMatch.Begin(index)
  StatSlot.Begin(index)
  local parsed, fullNames = {}, {}
  for _, item in ipairs(names) do
    pause()
    if parsed[item.name] == nil then
      local phrase, words = Aliases.Normalize(item.name)
      parsed[item.name] = phrase and { phrase = phrase, words = words } or false
      if phrase then
        fullNames[phrase] = true
      end
    end
  end
  local blockedList = parseBlocked(blocked or {}, fullNames, pause)
  local owner, guard = uniqueWords(parsed, names, pause), guardSet(index)
  local records = {}
  for _, item in ipairs(names) do
    local info = parsed[item.name]
    if info then
      local words, entry = info.words, item.entry
      local full = recordFor(index, records, info.phrase, words[1], #words, true)
      addEntry(full, entry)
      addRanks(index.ranksOf, entry.group, words)
      addRanks(index.ranksOf, full, words)
      if type(entry.recipeKey) == "number" then -- a recipe link's spell ID (Tokenizer.linkIDs)
        index.recipeRecords[entry.recipeKey] = full
      end
      if #words == 1 then
        index.needsSecondWord[full] = true -- a one-word full name ("Shadowfang")
      end
      if not item.pending then
        if info.aliasGroup ~= entry.group then -- aliases depend on the group (kind c)
          info.aliases, info.aliasGroup = aliasesOf(item.name, info, entry.group, owner, guard), entry.group
        end
        local aliases = info.aliases
        for k = 1, #aliases, 4 do
          -- §6.3 4.2: a full name beats its own alias, so a phrase that is some recipe's full
          -- name holds full-name entries only, and a blocked recipe's name keeps its own list.
          local owned = fullNames[aliases[k]]
          if owned ~= true then
            local record = owned or recordFor(index, records, aliases[k], aliases[k + 1], aliases[k + 2], false)
            addEntry(record, entry)
            addRanks(index.ranksOf, record, words)
            markKind(index.needsSecondWord, notKindC, record, aliases[k + 3])
          end
        end
        StatSlot.Add(index, item.name, words, entry)
      end
    end
    pause()
  end
  addBlocked(index, records, blockedList, pause)
  StatSlot.Finish(index, pause)
  addJoins(index, records, pause)
  shareEntryLists(index, records, pause)
end

ns.Aliases = Aliases
return Aliases
