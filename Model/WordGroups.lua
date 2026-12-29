local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local Constants = ns.Constants or require("CraftAlert.Core.Constants")
local Slicer = ns.Slicer or require("CraftAlert.Core.Slicer")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local ProfessionWords = ns.ProfessionWords or require("CraftAlert.Model.ProfessionWords")
local Candidates = ns.MatchCandidates or require("CraftAlert.Model.MatchCandidates")
local PhraseMatch = ns.PhraseMatch or require("CraftAlert.Model.PhraseMatch")

-- Spec §6.3 step 4.4 (wordIndex intersection, distinct groups, profession tie-break; the union
-- for slot words of different slots alone, user ruling 2026-10-24) and the structures it
-- reads, built with the index from wordIndex:
--   groupWords[group] = { word = true, ... }: the words whose wordIndex list holds the group,
--     one shared set per distinct word set (a list holds every entry of a group, because a
--     group's words come from its item, so membership is a per-group question);
--   wordSets[word] = { set, ... }: the distinct groupWords sets holding word (a few dozen), so
--     a line whose words no group has together is rejected without walking a list;
--   setCounts[word] = { { [profession] = number of groups }, ... }: how many groups have each set of wordSets[word],
--     so the union of words that share a recipe is counted without walking their lists;
--   wordInfo[word] = { groupCount, prof, entries, byProf, profs, split }: step 4.4's decision
--     for that word alone, and byProf[key] the same decision over one profession's entries
--     only (absent when it has none), for a line that names a profession; byProf is nil when
--     one profession has every entry (narrowedInfo); profs lists byProf's keys in entry order;
--     split is true when a recipe of the word has entries of several professions
--     (byProfession).
-- A line that names an armor slot without an armor type takes the sender's armor word
-- (docs/specs/2026-10-20-class-armor-design.md §4 rules 2-7), except while an Enchanting word
-- is tried (the 2026-10-20 and 2026-10-22 rulings in the -notes.md beside it) or a cloak or bag
-- stands beside the one piece (user ruling 2026-12-28): one class lookup at most, only adding
-- words, never uncounting one that counts today.
-- Every wordIndex list keeps one global entry order (build order), so an intersection walked
-- in any list's order comes out in the first list's order. Match is hot path: module-level
-- buffers only.
local WordGroups = {}

local pairs = pairs
local ipairs = ipairs
local lower = string.lower
local HandWord = Slang.HandWord
local slangWords, ambiguous, everydaySlot = Slang.wordSet, Slang.ambiguous, Slang.everydaySlot
local buyerWords = Constants.buyerWords
local MAX_WORDS = 6 -- distinct slang words per line (§6.3 step 4.4; bounds the §4.4 max)

-- §6.4 profession words: a line holding one narrows step 4.4 to that profession (user ruling
-- 2026-10-21); with several, to the first that still has a candidate, Enchanting before the
-- others in line order (user ruling 2026-10-22).
-- Class-armor §4 rule 2(c) crafting cues: the fixed cue words and every profession word;
-- fillers may sit between a cue word and the ambiguous word it partners.
local enchantingWords, cueWords, fillerWords = {}, {}, {}
WordGroups.cueWords = cueWords -- Matcher's time rule reads it
for _, word in ipairs(Constants.craftCueWords) do
  cueWords[word] = true
end
for _, word in ipairs(Constants.cueFillerWords) do
  fillerWords[word] = true
end
for _, entry in ipairs(ProfessionWords.entries) do
  for _, word in ipairs(entry.words) do
    cueWords[word] = true
    if entry.englishName == "enchanting" then
      enchantingWords[word] = true
    end
  end
end

-- In-game C26 (2026-10-25): the word set of a worn item without words (index.wordlessGear), so
-- a slot word drops it (MatchCandidates entryKept) where a group without a set stays.
local NO_WORDS = {}

-- The sliced build pauses between the walks over one word list (weighted by its length), and
-- every LIST_CHUNK entries inside byProfession's split, a list's longest walk, so no list's
-- step 4.4 work runs whole without a pause.
local LIST_CHUNK = 64

-- groupWords by inversion of wordIndex: each group walks a trie of word sets in pairs()
-- order (the same order for every group), so groups with equal word sets end on one node and
-- share its set.
local function buildGroupWords(index, pause)
  local root = { set = {}, children = {} }
  local nodeOf, profOf = {}, {}
  for word, list in pairs(index.wordIndex) do
    pause(#list)
    for _, entry in ipairs(list) do
      local group = entry.group
      local node = nodeOf[group] or root
      if node.word ~= word then -- a group with several entries is listed once per entry
        local child = node.children[word]
        if child == nil then
          local set = { [word] = true }
          for known in pairs(node.set) do
            set[known] = true
          end
          child = { set = set, children = {}, word = word }
          node.children[word] = child
        end
        nodeOf[group], profOf[group] = child, entry.prof
      end
    end
  end
  local groupWords, wordSets, setCounts, countsOf = {}, {}, {}, {}
  for group in pairs(index.wordlessGear) do
    groupWords[group] = NO_WORDS
  end
  for group, node in pairs(nodeOf) do
    pause()
    local set = node.set
    groupWords[group] = set
    local counts = countsOf[set]
    if counts == nil then
      counts = {}
      countsOf[set] = counts
      for word in pairs(set) do
        local sets = wordSets[word] or {}
        wordSets[word], setCounts[word] = sets, setCounts[word] or {}
        sets[#sets + 1] = set
        setCounts[word][#sets] = counts
      end
    end
    local prof = profOf[group]
    if prof ~= nil then
      counts[prof] = (counts[prof] or 0) + 1
    end
  end
  index.groupWords, index.wordSets, index.setCounts = groupWords, wordSets, setCounts
end

-- Per-line marks on groupWords sets (setMark[set] == mark), so an intersection checks one
-- set per entry instead of every word.
local setMark = {}

-- Marks with mark the word sets of words[k] (sets) that hold every words[1..n]. → whether
-- some group has them all.
local function markSetsWithAll(sets, words, n, mark)
  local any = false
  for s = 1, #sets do
    local set, all = sets[s], true
    for w = 1, n do
      if not set[words[w]] then
        all = false
        break
      end
    end
    if all then
      setMark[set], any = mark, true
    end
  end
  return any
end

-- Step 4.4 on one list: one recipe → its entries; several → the best profession's entries.
-- seenIn[group] == list: the group was already met in this list. pause: between its walks.
local function infoFor(list, rank, seenIn, pause)
  local firstOfGroup = {}
  for _, entry in ipairs(list) do
    if seenIn[entry.group] ~= list then
      seenIn[entry.group] = list
      firstOfGroup[#firstOfGroup + 1] = entry
    end
  end
  if #firstOfGroup == 1 then
    return { groupCount = 1, prof = list[1].prof, entries = list }
  end
  pause(#list)
  local prof = Candidates.BestProfession(firstOfGroup, #firstOfGroup, rank)
  local entries = {}
  for _, entry in ipairs(list) do
    if prof ~= nil and entry.prof == prof then
      entries[#entries + 1] = entry
    end
  end
  return { groupCount = #firstOfGroup, prof = prof, entries = entries }
end

-- infoFor over the entries of profession prof alone: the tie-break would pick prof and the
-- filter would copy list, so only the distinct recipes are counted.
local function soleInfo(list, prof, seenIn)
  local groupCount = 0
  for _, entry in ipairs(list) do
    if seenIn[entry.group] ~= list then
      seenIn[entry.group], groupCount = list, groupCount + 1
    end
  end
  return { groupCount = groupCount, prof = prof, entries = list }
end

-- info.byProf for list: the entries of each profession, then their soleInfo in place. nil when
-- one profession has every entry (most words), so the index holds no table for it. Also → its
-- professions in list order (info.profs: the step 4.4 tie-break order), and whether a recipe
-- of list has entries of several professions (or of one and of none), so its soleInfo counts
-- add up to more than the step 4.4 tie-break counts (firstIn[group] == list: profOf[group] is
-- its first entry's profession, false for none).
local function byProfession(list, seenIn, firstIn, profOf, pause)
  local only = list[1] and list[1].prof
  for _, entry in ipairs(list) do
    if entry.prof ~= only then
      only = nil
      break
    end
  end
  if only ~= nil then
    return nil, nil, false
  end
  local byProf, profs, split = {}, {}, false
  for k, entry in ipairs(list) do
    if k % LIST_CHUNK == 0 then
      pause(LIST_CHUNK)
    end
    local prof, group = entry.prof, entry.group
    if firstIn[group] ~= list then
      firstIn[group], profOf[group] = list, prof or false
    elseif profOf[group] ~= (prof or false) then
      split = true
    end
    if prof ~= nil then
      local entries = byProf[prof]
      if entries == nil then
        entries = {}
        byProf[prof], profs[#profs + 1] = entries, prof
      end
      entries[#entries + 1] = entry
    end
  end
  pause(#list)
  for _, prof in ipairs(profs) do
    byProf[prof] = soleInfo(byProf[prof], prof, seenIn)
  end
  return byProf, profs, split
end

-- A word's step 4.4 decision over profession prof's entries only, or nil when it has none.
local function narrowedInfo(info, prof)
  local byProf = info.byProf
  if byProf == nil then
    return info.prof == prof and info or nil
  end
  return byProf[prof]
end

-- User ruling 2026-10-24 ("either slot counts", R2): index.slotsOf[word] = { set, ... }, the word
-- sets (as keys) of the equip slots that name word, so slot words of different slots ("neck
-- ring") are told from one slot's synonyms ("ring finger"). An extraSlang key whose target is a
-- word of a slot joins that slot's set (the target is matched against the slot's own words, as
-- ItemKeywords does); a key whose target is a type word joins none.
-- index.armorFree[word]: a word of the cloaks or bags, whose recipes no armor type parts (user ruling 2026-12-28).
local function buildSlotsOf(index)
  local slotsOf, armorFree = {}, {}
  for slot, words in pairs(Slang.slots) do
    local set, joined = {}, {}
    for _, word in ipairs(words) do
      set[word] = true
    end
    for key, target in pairs(index.extraSlang) do
      key = lower(key)
      if key ~= "" and set[lower(target)] then
        joined[#joined + 1] = key
      end
    end
    for _, key in ipairs(joined) do
      set[key] = true
    end
    for word in pairs(set) do
      local sets = slotsOf[word] or {}
      slotsOf[word] = sets
      sets[#sets + 1] = set
      armorFree[word] = armorFree[word] or slot == "INVTYPE_CLOAK" or slot == "INVTYPE_BAG" or nil
    end
  end
  index.slotsOf, index.armorFree = slotsOf, armorFree
end

-- The ambiguous words whose slot takes an armor type, so "LF legs" can become "<armor> legs";
-- ring, band and back have none.
local buyerSlotWords = {}
for _, word in ipairs({ "head", "legs", "leg", "hands", "hand", "feet", "hood", "vest" }) do
  buyerSlotWords[word] = true
end

-- User ruling 2026-10-24 ("LF legs from a warrior means he is looking for a blacksmith with
-- legs"): armorInfo[armor][word] = the step 4.4 decision (an info, as wordInfo) for the two-word
-- line "<armor> <word>", for each armor slot word and armor word with a recipe. A known class
-- turns "LF legs" into exactly that line, so Match answers it from here, not by walking the
-- word's list on every such line; walkPieces sums the infos of its pieces.
-- A pair with no recipe has no info (the walk then finds nothing, as before). list: every entry of
-- the pair. A cloak or bag word has its own decision under every armor word, for walkPieces.
local function entriesWith(list, groupWords, armor)
  local both = {}
  for _, entry in ipairs(list) do
    if groupWords[entry.group][armor] then
      both[#both + 1] = entry
    end
  end
  return both
end

local function buildArmorInfo(index, build, pause)
  local wordIndex, tags = index.wordIndex, index.armorTags
  index.armorInfo = {}
  for armor, armorTag in pairs(tags) do
    if armorTag == "type" then
      local infos, infoOf = {}, {}
      for word, tag in pairs(tags) do
        local list = tag == "slot" and wordIndex[word]
        if list and wordIndex[armor] ~= nil then
          if infoOf[list] == nil then -- synonyms share a list, so one info
            local both = entriesWith(list, index.groupWords, armor)
            pause(#list)
            infoOf[list] = both[1] ~= nil and build(both)
            if both[1] ~= nil then
              infoOf[list].list = both
            end
          end
          infos[word] = infoOf[list] or nil
        end
      end
      for word in pairs(index.armorFree) do
        infos[word] = index.wordInfo[word]
      end
      index.armorInfo[armor] = infos
    end
  end
end

-- Index build (also after a test adds wordIndex words): fills slotsOf, groupWords, wordInfo and
-- the profession key of every profession word (professionKeys). pause (optional) runs inside
-- the long loops, weighted by a word's list length, and between the walks of one list
-- (LIST_CHUNK): Index's sliced build yields there.
function WordGroups.Build(index, pause)
  pause = pause or Slicer.NoPause
  buildSlotsOf(index)
  buildGroupWords(index, pause)
  local rank = {}
  for i, key in ipairs(index.professionOrder or {}) do
    rank[key] = i
  end
  local isClassic = FlavorCompat.isClassic
  index.enchantingKey = ProfessionWords.KeyFor("enchanting", isClassic)
  index.professionKeys = {}
  for _, entry in ipairs(ProfessionWords.entries) do
    for _, word in ipairs(entry.words) do
      index.professionKeys[word] = ProfessionWords.KeyFor(word, isClassic)
    end
  end
  local seenIn, firstIn, profOf, infoOf = {}, {}, {}, {}
  local function build(list)
    local info = infoFor(list, rank, seenIn, pause)
    pause(#list)
    local byProf, profs, split = byProfession(list, seenIn, firstIn, profOf, pause)
    if byProf ~= nil and info.groupCount > 1 and info.prof ~= nil then
      info.entries = byProf[info.prof].entries -- the same entries in the same order, held once
    end
    info.byProf, info.profs = byProf, profs
    if split then
      info.split = true
    end
    return info
  end
  -- A word's info depends on its list alone, so words that share a list (Index.Build, user
  -- ruling 2026-10-24 "Share synonym lists") share its info, built once.
  index.wordInfo = {}
  for word, list in pairs(index.wordIndex) do
    infoOf[list] = infoOf[list] or build(list)
    index.wordInfo[word] = infoOf[list]
    pause(#list)
  end
  buildArmorInfo(index, build, pause)
end

-- §6.4: an ambiguous word counts only when another wordIndex word or a step 4.2 phrase match
-- (hasSet) is in the line, or a crafting cue word is next to it (cued, cuedAt). One more way,
-- for the armor slot words below (buyerBefore): a buyer word next to it, counted only through
-- the sender's armor word (user ruling 2026-10-24, "LF legs from a warrior means he is looking for a
-- blacksmith with legs").
local function counts(token, first, other, hasSet, cued)
  if not ambiguous[token] then
    return true
  end
  return hasSet or cued or (first ~= nil and first ~= token) or other ~= nil
end

-- Per-line buffers: the distinct counted words (a repeated word intersects once), found
-- with stamps on the words (stamped per word, though synonyms share a list). lineLists[k] is the
-- list of lineWords[k], false for a recognized slang word nobody can craft (emptyCount of them).
-- wordStamp[word]: stamp counted, skipped
-- counted but left out of the union (walkSlots: nobody crafts it, or an ambiguous word with
-- no cue next to it), -stamp an ambiguous word left uncounted. stamp steps by 2.
-- buyerOnly[1..buyerCount]: the words counted by a buyer word alone (Match drops the line
-- unless the sender's armor word is inferred or a later cue promotes them to stamp).
local lineWords, lineLists, lineCount, emptyCount = {}, {}, 0, 0
local wordStamp = {}
local buyerOnly, buyerCount = {}, 0
local stamp, skipped = 0, 1
-- The profession keys the line names, in narrowing order (Enchanting first, then line order,
-- each once: namedStamp[key] == stamp): named[1..namedCount].
local named, namedCount, namedStamp = {}, 0, {}
-- Per-line state collect leaves for Match: whether the sender's armor word may be inferred
-- (class-armor §4 rule 2: a slot without an armor type), and whether the line names an
-- Enchanting word (then named[1] is its key).
local inferable, enchantingNamed = false, false

-- The unions' buffers: the usable words, their infos and lists, why without the skipped
-- words, and each profession's summed recipe count (profSum[key] while profStamp[key] ==
-- unionStamp; sumProfs[1..sumCount] the keys).
local unionWords, unionInfos, unionLists, unionWhy = {}, {}, {}, {}
local profSum, profStamp, sumProfs, sumCount, unionStamp = {}, {}, {}, 0, 0
-- walkPieces' buffers: the armor slot words the line names as pieces, its armor type word (nil: none
-- typed), and the pieces somebody crafts (pieceStamp[word] == stamp).
local pieceWords, pieceCount, typeWord, pieceStamp = {}, 0, nil, {}
-- What else collectPieces finds beside one piece in a line without a step 4.2 set: a cloak or bag (hasArmorFree)
-- and everyday slot words with no cue word next to them (hasEveryday, only where an armor word is typed or may be
-- inferred: "legs, head to org" asks for nothing).
local hasArmorFree, hasEveryday = false, false

-- New index: drop the lists the last line kept, the stamps and the set marks.
function WordGroups.Reset()
  lineWords, lineLists, lineCount, wordStamp, setMark = {}, {}, 0, {}, {}
  unionWords, unionInfos, unionLists, unionWhy = {}, {}, {}, {}
  profSum, profStamp, sumProfs, sumCount, pieceStamp = {}, {}, {}, 0, {}
end

-- The first two distinct wordIndex words of the line (§6.4: what an ambiguous word needs).
local function firstWords(wordIndex, tokens, count, breakBefore)
  local first, other = nil, nil
  for i = 1, count do
    -- "off hand" partners as "offhand"; a "main/one/two hand" hand partners nothing (Slang.HandWord).
    local token = tokens[i]
    if token == "hand" then
      token = HandWord(tokens, i, breakBefore)
    end
    local word = token and wordIndex[token]
    if word and first == nil then
      first = token
    elseif word and other == nil and token ~= first then
      other = token
      break -- both found: later tokens change neither
    end
  end
  return first, other
end

-- Whether the first non-filler token from tokens[i] in direction step (-1 or 1) is a cue
-- word with nothing but spaces between (breakBefore: Tokenizer.BreakBefore). The words are
-- read first and breakBefore, a string search, is asked only when a cue word was reached, so
-- an uncued repeat of an ambiguous word costs table lookups alone.
-- The line's intent token (Match sets it): a word that is both ("recraft") is never also its
-- own cue, so "will recraft legs for tips" stays silent (user ruling 2026-10-24).
local lineIntent = nil

local function cuedFrom(tokens, count, breakBefore, i, step)
  local k = i + step
  while k >= 1 and k <= count and fillerWords[tokens[k]] do
    k = k + step
  end
  if k < 1 or k > count or not cueWords[tokens[k]] or tokens[k] == lineIntent then
    return false
  end
  local low, high = i, k
  if step < 0 then
    low, high = k, i
  end
  for j = low + 1, high do
    if breakBefore(j) then
      return false
    end
  end
  return true
end

-- §6.4, user ruling 2026-10-21: whether a crafting cue word is the token right before or
-- after tokens[i], past filler words but never past punctuation. lineCue: whether the line
-- holds a cue word at all (nil until the first ask, collect resets it); a line without one
-- answers false at once, so a long run of one uncounted word with filler between costs one
-- scan, not a walk per repeat.
local lineCue = nil

local function cuedAt(tokens, count, breakBefore, i)
  if lineCue == nil then
    lineCue = false
    for k = 1, count do
      if cueWords[tokens[k]] then
        lineCue = true
        break
      end
    end
  end
  return lineCue and (cuedFrom(tokens, count, breakBefore, i, -1) or cuedFrom(tokens, count, breakBefore, i, 1))
end

-- Whether the token right before tokens[i] is a buyer word with nothing between them (no
-- filler word, no punctuation or link: breakBefore).
local function buyerBefore(tokens, breakBefore, i)
  return i > 1 and buyerWords[tokens[i - 1]] == true and not breakBefore(i)
end

-- Whether token was counted by a buyer word alone on this line.
local function isBuyerOnly(token)
  for k = 1, buyerCount do
    if buyerOnly[k] == token then
      return true
    end
  end
  return false
end

-- Whether a word counted by a buyer word alone is still unpromoted (no cue word counted it
-- since): it needs the sender's armor word, so it is no word of the line until that is inferred.
local function buyerPending()
  for k = 1, buyerCount do
    if wordStamp[buyerOnly[k]] ~= stamp then
      return true
    end
  end
  return false
end

-- Adds a profession key the line names to named once: an Enchanting key in front, any other
-- after the keys already there (line order).
local function addNamed(key, front)
  if namedStamp[key] == stamp then
    return
  end
  namedStamp[key], namedCount = stamp, namedCount + 1
  if not front then
    named[namedCount] = key
    return
  end
  for n = namedCount, 2, -1 do
    named[n] = named[n - 1]
  end
  named[1] = key
end

-- Fills lineWords/lineLists (the first MAX_WORDS distinct counted words; later new words
-- are skipped), emptyCount, Candidates.wordWhy, named and the inferArmor line state. → why
-- count.
-- inferable (§4 rule 2) is decided on every scanned word, counted or not: a slot without an
-- armor type (an ambiguous slot needs a cue next to it, or for buyerSlotWords a buyer word); an
-- Enchanting word is tried first without it (Match; user rulings 2026-10-20 and 2026-10-22). A
-- repeat of a word already decided (wordStamp) takes the same decision at once, since nothing it
-- depends on changed; only a cue (cuedAt) or buyer word (buyerBefore) next to the repeat can
-- count an uncounted one, or a cue put a skipped one in the union.
-- The first two wordIndex words are found only when an ambiguous word needs them (most lines
-- have none).
-- A buyer word directly before an armor slot word (buyerSlotWords) that counts no other way
-- counts it too, but "skipped" and in buyerOnly: it sets sawCuedSlot, so the sender's armor
-- word may be inferred, and Match drops the line when none is (user ruling 2026-10-24).
local function collect(index, tokens, count, breakBefore, hasSet)
  local wordIndex, tags, professionKeys = index.wordIndex, index.armorTags, index.professionKeys
  local first, other, scanned, enchanting = nil, nil, false, false
  local sawType, sawPlainSlot, sawCuedSlot = false, false, false
  local why, whyCount = Candidates.wordWhy, 0
  lineCount, namedCount, emptyCount, buyerCount, stamp = 0, 0, 0, 0, stamp + 2
  skipped, lineCue = stamp + 1, nil
  for i = 1, count do
    -- "off hand" counts as "offhand"; a "main/one/two hand" hand: no count, no why, no inference
    -- flag (Slang.HandWord).
    local token = tokens[i]
    if token == "hand" then
      token = HandWord(tokens, i, breakBefore)
    end
    local seen = wordStamp[token]
    if token then
      if seen == stamp then
        whyCount = whyCount + 1
        why[whyCount] = token
      elseif seen == skipped then
        local promoted = lineCue ~= false and wordIndex[token] and cuedAt(tokens, count, breakBefore, i)
        if promoted then
          wordStamp[token] = stamp
        end
        -- A buyer-only word promoted by this cue already has its why token ("LF legs, crafter for
        -- legs" says "legs" once, as without the buyer word).
        if not (promoted and isBuyerOnly(token)) then
          whyCount = whyCount + 1
          why[whyCount] = token
        end
      elseif seen ~= -stamp or cuedAt(tokens, count, breakBefore, i) or buyerBefore(tokens, breakBefore, i) then
        local key = professionKeys[token]
        if key ~= nil and not PhraseMatch.IsOwnCharacter(i) then -- "bags for my bs alt"
          local isEnchanting = enchantingWords[token] == true
          enchanting = enchanting or isEnchanting
          addNamed(key, isEnchanting)
        end
        local list = wordIndex[token]
        if (list or slangWords[token]) and lineCount < MAX_WORDS then
          local tag, ambiguousSlot, cued, uncued, buyer = tags[token], false, false, false, false
          if ambiguous[token] then
            if not scanned then
              first, other = firstWords(wordIndex, tokens, count, breakBefore)
              scanned = true
            end
            ambiguousSlot, cued = tag == "slot", cuedAt(tokens, count, breakBefore, i)
            uncued = not cued
          end
          local counted = counts(token, first, other, hasSet, cued)
          if not counted and ambiguousSlot and buyerSlotWords[token] then
            buyer = buyerBefore(tokens, breakBefore, i)
            counted = buyer
          end
          sawType = sawType or tag == "type"
          sawPlainSlot = sawPlainSlot or (tag == "slot" and not ambiguousSlot)
          sawCuedSlot = sawCuedSlot or (ambiguousSlot and (cued or buyer))
          if counted then
            if list == nil then
              emptyCount = emptyCount + 1
            end
            wordStamp[token] = (list == nil or uncued) and skipped or stamp
            if buyer then
              buyerCount = buyerCount + 1
              buyerOnly[buyerCount] = token
            end
            lineCount = lineCount + 1
            lineWords[lineCount], lineLists[lineCount] = token, list or false
            whyCount = whyCount + 1
            why[whyCount] = token
          else
            wordStamp[token] = -stamp
          end
        end
      end
    end
  end
  inferable, enchantingNamed = not sawType and (sawPlainSlot or sawCuedSlot), enchanting
  return whyCount
end

-- Whether the line names a want: the last Match's collect counted a word or met a profession word
-- (any profession, whether a character has it or not), or a token anywhere is a word collect
-- knows (wordIndex or Slang.wordSet, collect's test) or an extraSlang key (indexed or not), even
-- one collect left uncounted for want of a cue, apart from everyday chat words (Slang.everydaySlot:
-- "LF crafter, back in 5" stays bare) other than "ring" or "rings" (user ruling 2026-10-28: "LF crafter, ring
-- me" names a ring; PhraseMatch R4 still reads it as everyday). Matcher's "LF crafter" step reads
-- it, so a bare line is told from one step 4.4 just could not match (user ruling 2026-10-28: a named want beats the
-- armor guess). Same tokens and count as that Match. No HandWord here: collect
-- always counts an "off hand" ("offhand" is in Slang.wordSet), so such a line returns above.
function WordGroups.NamedWant(index, tokens, count)
  if lineCount > 0 or namedCount > 0 then
    return true
  end
  local wordIndex, slang, extraSlang = index.wordIndex, slangWords, index.extraSlang
  for i = 1, count do
    local token = tokens[i]
    if (wordIndex[token] or slang[token] or extraSlang[token]) and (token == "ring" or token == "rings" or not everydaySlot[token]) then
      return true
    end
  end
  return false
end

-- Class-armor §4 rule 7: the sender's armor word joins the counted words (after the line's
-- own, outside the MAX_WORDS cap) with its "<armor> (<class>)" why label. A cued ambiguous
-- slot word (§4 rule 5) already counts through its cue word (collect).
-- → why count, or nil when the intersection is empty. No class → the line as collected.
local function inferArmor(index, hasSet, classArmor, whyCount)
  local armor, label = classArmor()
  if armor == nil then
    return whyCount
  end
  local list = index.wordIndex[armor]
  if list == nil then -- a recognized slang word with no entries empties the intersection,
    return hasSet and whyCount or nil -- but a step 4.2 set ignores it (see keepSetWords)
  end
  lineCount = lineCount + 1
  lineWords[lineCount], lineLists[lineCount] = armor, list
  Candidates.wordWhy[whyCount + 1] = label
  return whyCount + 1, true
end

-- Narrows step 4.2's set by lineWords[1..own].
local function keepOwnWords(index, own)
  local groupWords = index.groupWords
  for k = 1, own do
    Candidates.KeepWord(groupWords, lineWords[k])
  end
end

-- Narrows the candidates to the first of named[from..namedCount] that keeps one. → whether one did, or
-- the line names no profession.
local function keepNamed(from)
  for n = from, namedCount do
    if Candidates.KeepProf(named[n], true) then
      return true
    end
  end
  return namedCount == 0
end

-- Narrows step 4.2's set by the line's words, then to the first of named[from..namedCount]
-- that keeps a candidate (none left when no named one does). An inferred armor word goes last
-- and only when some recipe is left: a named set never loses to the sender's class (user
-- ruling 2026-10-20), so the word and its why label drop out. → why count.
local function keepSetWords(index, whyCount, inferred, from)
  keepOwnWords(index, inferred and lineCount - 1 or lineCount)
  if not keepNamed(from) then
    Candidates.KeepProf(named[1])
  end
  local groupWords = index.groupWords
  if inferred and not Candidates.KeepWord(groupWords, lineWords[lineCount], true) then
    return whyCount - 1
  end
  return whyCount
end

-- The list step 4.4 walks for the line's words narrowed to profession prof (nil: not
-- narrowed): the smallest one; with a profession, of each word's precomputed list of that
-- profession only, so the narrowing never walks a big list of other professions. → the list
-- and its word's position, or nil when a word has no entry of prof (an empty intersection).
local function smallestListFor(index, prof)
  local smallest, smallestList = 0, nil
  for k = 1, lineCount do
    local list = lineLists[k]
    if prof ~= nil then
      local info = narrowedInfo(index.wordInfo[lineWords[k]], prof)
      if info == nil then
        return nil
      end
      list = info.entries
    end
    if smallestList == nil or #list < #smallestList then
      smallest, smallestList = k, list
    end
  end
  return smallestList, smallest
end

local function noBreak()
  return false
end

-- Whether words[1..n] (several) are all slot words that no one slot names together ("neck
-- ring", not "ring finger" or "cloth hands").
local function differentSlots(slotsOf, words, n)
  for k = 1, n do
    if slotsOf[words[k]] == nil then
      return false
    end
  end
  local sets = slotsOf[words[1]]
  for s = 1, #sets do
    local set, all = sets[s], true
    for k = 2, n do
      if not set[words[k]] then
        all = false
        break
      end
    end
    if all then
      return false
    end
  end
  return true
end

-- User ruling 2026-12-28: a cloak or bag has no armor type, so beside one piece and a typed one ("cloth gloves
-- and cloak") it is a piece too, of any type.
local function addArmorFree(armorFree)
  for k = 1, lineCount do
    local word = lineWords[k]
    if armorFree[word] and wordStamp[word] == stamp then
      pieceCount = pieceCount + 1
      pieceWords[pieceCount] = word
    end
  end
end

-- User ruling 2026-12-27 ("alert if I can craft one"): fills pieceWords with the line's armor slot
-- words and typeWord with its armor type. → whether they are pieces of two slots or more, of one
-- type at most ("plate boots helm"). Everyday slot words (Slang.everydaySlot, not the wider
-- Slang.ambiguous: "plate chest legs" is gear) are pieces only next to a cue word, so "LF plate
-- boots, back in 5" and "head to org" name one piece. Another slot's word ("neck") is no piece and
-- hides none, nor is a cloak or bag beside two pieces; a weapon kind keeps the line to the intersection.
local function collectPieces(index, hasSet)
  local tags, slotsOf, armorFree = index.armorTags, index.slotsOf, index.armorFree
  local free, everyday = false, false
  pieceCount, typeWord, hasArmorFree, hasEveryday = 0, nil, false, false
  for k = 1, lineCount do
    local word = lineWords[k]
    local tag = tags[word]
    if tag == "type" then
      if typeWord ~= nil then
        return false
      end
      typeWord = word
    elseif slotsOf[word] == nil then
      return false
    elseif everydaySlot[word] and wordStamp[word] ~= stamp then
      everyday = true
    elseif tag == "slot" then
      pieceCount = pieceCount + 1
      pieceWords[pieceCount] = word
    elseif armorFree[word] then
      free = true
    end
  end
  if pieceCount > 1 and differentSlots(slotsOf, pieceWords, pieceCount) then
    return true
  elseif pieceCount == 0 or hasSet then
    return false
  end
  hasArmorFree, hasEveryday = free, everyday and (typeWord ~= nil or inferable)
  if free and typeWord ~= nil then
    addArmorFree(armorFree)
    return true
  end
  return false
end

-- User ruling 2026-12-28 ("LF robe, back in 5"): leaves the everyday slot words with no cue out of the line and of
-- why, as the unions do, so they do not empty the intersection with the armor word. → why count.
local function dropEveryday(why, whyCount)
  local kept, keptWhy = 0, 0
  for k = 1, lineCount do
    local word, list = lineWords[k], lineLists[k]
    if not everydaySlot[word] or wordStamp[word] == stamp then
      kept = kept + 1
      lineWords[kept], lineLists[kept] = word, list
    elseif not list then
      emptyCount = emptyCount - 1
    end
  end
  for k = 1, whyCount do
    local word = why[k]
    if not everydaySlot[word] or wordStamp[word] == stamp then
      keptWhy = keptWhy + 1
      why[keptWhy] = word
    end
  end
  lineCount = kept
  return keptWhy
end

-- Drops from unionWords[1..n] each word whose recipes all hold an earlier kept word ("finger
-- neck necklace": every necklace is a neck), so the union and its order stay the same. → the
-- words kept, and whether two of them still share a recipe (their recipe counts would count
-- it twice).
local function dropCovered(wordSets, n)
  local kept, shared = 0, false
  for k = 1, n do
    local word = unionWords[k]
    local sets, covered, overlaps = wordSets[word], false, false
    for j = 1, kept do
      local earlier, hits = unionWords[j], 0
      for s = 1, #sets do
        if sets[s][earlier] then
          hits = hits + 1
        end
      end
      covered, overlaps = covered or hits == #sets, overlaps or hits > 0
    end
    if not covered then
      kept, shared = kept + 1, shared or overlaps
      unionWords[kept] = word
    end
  end
  return kept, shared
end

local function addSum(prof, groups)
  if prof == nil then
    return
  end
  if profStamp[prof] ~= unionStamp then
    profStamp[prof], profSum[prof], sumCount = unionStamp, 0, sumCount + 1
    sumProfs[sumCount] = prof
  end
  profSum[prof] = profSum[prof] + groups
end

-- Adds info's recipes to profSum, per profession in list order (so BestCounted breaks a tie
-- as Decide does, on the first candidate). → their count.
local function addSums(info)
  local byProf = info.byProf
  if byProf == nil then
    addSum(info.prof, info.groupCount)
  else
    local profs = info.profs
    for k = 1, #profs do
      addSum(profs[k], byProf[profs[k]].groupCount)
    end
  end
  return info.groupCount
end

local countedSet = setmetatable({}, { __mode = "k" }) -- [word set] = unionStamp: counted for this union

-- Counts the recipes of unionWords[1..n] once each into profSum, for the professions addSums met: words that share a
-- recipe ("1h off-hand") also share its word set. → their count.
local function countShared(index, n)
  local wordSets, setCounts, total = index.wordSets, index.setCounts, 0
  for k = 1, sumCount do
    profSum[sumProfs[k]] = 0
  end
  for k = 1, n do
    local sets, setCount = wordSets[unionWords[k]], setCounts[unionWords[k]]
    for s = 1, #sets do
      local set = sets[s]
      if countedSet[set] ~= unionStamp then
        countedSet[set] = unionStamp
        local perProf = setCount[s]
        for p = 1, sumCount do
          local groups = perProf[sumProfs[p]] or 0
          profSum[sumProfs[p]], total = profSum[sumProfs[p]] + groups, total + groups
        end
      end
    end
  end
  return total
end

-- The union of the recipes of unionWords[1..n] (infos[word]: the word's info), narrowed as walkNamed
-- narrows; why: unionWhy[1..whyCount]. The profession is picked from the words' precomputed recipe
-- counts, then only its entries are walked; a recipe two words share (dropCovered) is counted by word sets, and
-- one of several professions (info.split), or shared by pieces of an armor type, walks the whole union instead.
-- noItem: a profession lead for one recipe too. → whether it produced a match.
local function walkUnion(index, intentToken, infos, n, whyCount, from, to, noItem)
  local used, shared = dropCovered(index.wordSets, n)
  for name = from, namedCount > 0 and to or from do
    local prof, lists, total, whole = namedCount > 0 and named[name] or nil, 0, 0, false
    unionStamp, sumCount = unionStamp + 1, 0
    for k = 1, used do
      local known = infos[unionWords[k]]
      local info = known
      if prof ~= nil then
        info = narrowedInfo(known, prof)
      end
      if info ~= nil then
        lists = lists + 1
        unionInfos[lists] = info
        unionLists[lists] = prof and info.entries or known.list or index.wordIndex[unionWords[k]]
        total, whole = total + addSums(info), whole or info.split == true
      end
    end
    if shared and total > 0 then
      whole = whole or infos ~= index.wordInfo or countShared(index, used) < 2 -- one recipe: Decide names it
    end
    if total == 1 then
      return Candidates.DecideWord(intentToken, unionInfos[1], unionWhy, whyCount) and (not noItem or Candidates.Unclaim())
    elseif total > 0 and whole then
      Candidates.FromLists(unionLists, lists)
      return Candidates.Decide(intentToken, nil, 0, unionWhy, whyCount, noItem)
    elseif total > 0 then
      local best = Candidates.BestCounted(sumProfs, sumCount, profSum)
      if best == nil then
        return false
      end
      local narrowed = 0
      for k = 1, lists do
        local info = narrowedInfo(unionInfos[k], best)
        if info ~= nil then
          narrowed = narrowed + 1
          unionLists[narrowed] = info.entries
        end
      end
      Candidates.FromLists(unionLists, narrowed)
      Candidates.DecideProfession(intentToken, best, unionWhy, whyCount)
      return true
    end
  end
  return false
end

-- Step 4.4 for differentSlots (user ruling 2026-10-24: either slot counts): the union of the
-- words not skipped (wordStamp), without the skipped words in why.
local function walkSlots(index, intentToken, why, whyCount, from, to)
  local found, kept = 0, 0
  for k = 1, lineCount do
    if wordStamp[lineWords[k]] == stamp then
      found = found + 1
      unionWords[found] = lineWords[k]
    end
  end
  for k = 1, whyCount do
    if wordStamp[why[k]] == stamp then
      kept = kept + 1
      unionWhy[kept] = why[k]
    end
  end
  return walkUnion(index, intentToken, index.wordInfo, found, kept, from, to)
end

-- Step 4.4 for collectPieces: the recipes of armor type typeWord for any of the pieces (a cloak or bag:
-- of any type), those of step 4.2's set when it has some. Always a profession lead: the customer wants
-- more than the one item. Why leaves out the slot words that are no piece or that nobody crafts.
-- → whether it produced a match.
local function walkPieces(index, intentToken, hasSet, setWhy, setWhyCount, why, whyCount, from)
  local slotsOf, infos, found, kept = index.slotsOf, index.armorInfo[typeWord], 0, 0
  for k = 1, pieceCount do
    local word = pieceWords[k]
    if infos[word] ~= nil then
      found = found + 1
      unionWords[found] = word
    end
    if index.wordIndex[word] ~= nil then
      pieceStamp[word] = stamp
    end
  end
  for k = 1, whyCount do
    local word = why[k]
    if pieceStamp[word] == stamp or slotsOf[word] == nil then
      kept = kept + 1
      unionWhy[kept] = word
    end
  end
  if hasSet and Candidates.KeepPieces(index.groupWords, typeWord, pieceWords, pieceCount) then
    return keepNamed(from) and Candidates.Decide(intentToken, setWhy, setWhyCount, unionWhy, kept, true)
  end
  return walkUnion(index, intentToken, infos, found, kept, from, namedCount, true)
end

-- Step 4.4 over lineWords[1..lineCount] (at least one), narrowed to the first of
-- named[from..to] that has a candidate, or not narrowed when the line names no profession.
-- mark: this walk's setMark value. → whether it produced a match.
local function walkNamed(index, intentToken, why, whyCount, from, to, mark)
  if lineCount == 1 then
    local info = index.wordInfo[lineWords[1]]
    if namedCount == 0 then
      return Candidates.DecideWord(intentToken, info, why, whyCount)
    end
    for n = from, to do
      local narrowed = narrowedInfo(info, named[n])
      if narrowed ~= nil then
        return Candidates.DecideWord(intentToken, narrowed, why, whyCount)
      end
    end
    return false
  end
  if differentSlots(index.slotsOf, lineWords, lineCount) then
    return walkSlots(index, intentToken, why, whyCount, from, to)
  elseif emptyCount > 0 then
    return false -- the sender's armor word joined the slot words: an empty intersection
  end
  -- The word sets holding every word are the same whichever word's sets are walked, so they
  -- are marked once, from the first narrowed list found.
  local marked = nil
  for n = from, namedCount > 0 and to or from do
    local list, smallest = smallestListFor(index, namedCount > 0 and named[n] or nil)
    if list ~= nil then
      if marked == nil then
        marked = markSetsWithAll(index.wordSets[lineWords[smallest]], lineWords, lineCount, mark)
      end
      if not marked then
        return false
      end
      Candidates.FromListMarked(list, index.groupWords, setMark, mark)
      if Candidates.count > 0 then
        return Candidates.Decide(intentToken, nil, 0, why, whyCount)
      end
    end
  end
  return false
end

-- Step 4.4. hasSet: step 4.2 left several recipes in Candidates (setWhy[1..setWhyCount]).
-- classArmor: nil or the sender's armor word getter → armorWord, whyLabel or nil, called at
-- most once per line (class-armor §4 rule 8). breakBefore: Tokenizer.BreakBefore for tokens
-- (Matcher always passes it); nil only from a direct caller, whose tokens then have nothing
-- but spaces between them. A line naming professions narrows to the first in named order that
-- still has a candidate (user ruling 2026-10-22); when none has one, no match, and steps 4.5
-- and 4.6 follow (4.6: the first profession word in the line). → whether it produced a match
-- (left in Candidates' result).
function WordGroups.Match(index, tokens, count, intentToken, hasSet, setWhy, setWhyCount, classArmor, breakBefore)
  lineIntent = intentToken
  local why, whyCount = Candidates.wordWhy, collect(index, tokens, count, breakBefore or noBreak, hasSet)
  local pieces = collectPieces(index, hasSet)
  if hasEveryday and not pieces then
    whyCount = dropEveryday(why, whyCount)
  end
  -- A recognized slang word nobody can craft empties the intersection; only the union of slot
  -- words of different slots (user ruling 2026-10-24) and the pieces of one armor type skip it.
  if emptyCount > 0 and not pieces and (hasSet or not differentSlots(index.slotsOf, lineWords, lineCount)) then
    return false
  end
  local from, inferred = 1, nil
  if inferable and classArmor ~= nil then
    -- An Enchanting word is tried first, without the sender's armor and before the class
    -- lookup: an enchant ignores the asker's armor (user ruling 2026-10-20), so a word only a
    -- buyer word counts is no word of it (buyerPending). Only the professions named after it get
    -- the armor word (user ruling 2026-10-22).
    if enchantingNamed then
      if hasSet then
        keepOwnWords(index, lineCount)
        if Candidates.KeepProf(named[1], true) then
          return Candidates.Decide(intentToken, setWhy, setWhyCount, why, whyCount)
        end
      elseif lineCount > 0 and not buyerPending() and walkNamed(index, intentToken, why, whyCount, 1, 1, -stamp) then
        return true
      end
      if namedCount == 1 then
        return false -- nothing named after Enchanting, so no class lookup
      end
      from = 2
    end
    -- "LF robe and cloak": the sender's armor says nothing about the cloak (user ruling 2026-12-28), so every
    -- class gets what an unknown one gets, without the lookup.
    if not hasArmorFree then
      whyCount, inferred = inferArmor(index, hasSet, classArmor, whyCount)
      if whyCount == nil then
        return false
      end
    end
  end
  -- A word only a buyer word counts needs the sender's armor word: no class, no match.
  if inferred ~= true and buyerPending() then
    return false
  end
  if pieces and inferred == true then
    typeWord = lineWords[lineCount]
  end
  if pieces and typeWord ~= nil then
    return walkPieces(index, intentToken, hasSet, setWhy, setWhyCount, why, whyCount, from)
  end
  if inferred == true and not hasSet and namedCount == 0 and lineCount == 2 and emptyCount == 0 then
    -- "LF legs" from a known class: the line is the pair (word, armor word), decided at build.
    local byWord = index.armorInfo[lineWords[2]]
    local pair = byWord and byWord[lineWords[1]]
    if pair ~= nil then
      return Candidates.DecideWord(intentToken, pair, why, whyCount)
    end
  end
  if hasSet then
    whyCount = keepSetWords(index, whyCount, inferred, from)
    return Candidates.count > 0 and Candidates.Decide(intentToken, setWhy, setWhyCount, why, whyCount)
  end
  return lineCount > 0 and walkNamed(index, intentToken, why, whyCount, from, namedCount, stamp)
end

ns.WordGroups = WordGroups
return WordGroups
