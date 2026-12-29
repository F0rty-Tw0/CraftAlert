local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Candidates = ns.MatchCandidates or require("CraftAlert.Model.MatchCandidates")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Constants = ns.Constants or require("CraftAlert.Core.Constants")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local OwnBag = ns.OwnBag or require("CraftAlert.Model.OwnBag")

-- Spec §6.3 step 4.2: full names and aliases (phrase records), join pairs and link names.
-- Build side (Aliases calls Add per new record): phraseIds[firstWord] = id,
-- phraseWordRange[id] and phraseKeys, so a line position costs one lookup per word count.
-- Run is hot path: module-level buffers, no table or closure per line.
local PhraseMatch = {}

local byte = string.byte
local upper = string.upper
local find = string.find
local type = type

-- phraseKeys key = (((phraseIds[firstWord] * KEY_LENGTHS + #phrase) * KEY_WORDS + wordCount)
-- * KEY_LENGTHS + byte length of the second word, 0 for one word) * KEY_BYTES + last byte of
-- the phrase: a record's "shape". The second word's length splits the shapes that names built
-- on one pattern share ("enchant chest ..." / "enchant bracer ..."), so fewer lookups need a
-- byte compare. Below 2^53 for any id under 2^20.
local KEY_LENGTHS = 256 -- a chat line has at most 255 bytes
local KEY_WORDS = 128
local KEY_BYTES = 256
-- The same key expanded, so Run pays the first-word and second-word terms once per position:
-- id * ID_UNIT + #phrase * LENGTH_UNIT + wordCount * WORDS_UNIT + second * KEY_BYTES + last byte.
local WORDS_UNIT = KEY_LENGTHS * KEY_BYTES
local LENGTH_UNIT = KEY_WORDS * WORDS_UNIT
local ID_UNIT = KEY_LENGTHS * LENGTH_UNIT

local tokens, linkNames = Tokenizer.tokens, Tokenizer.linkNames
local linkIDs, linkTails = Tokenizer.linkIDs, Tokenizer.linkTails
local wordGroupsOnly = Slang.wordGroupsOnly
local BreakBefore = Tokenizer.BreakBefore
local HandWord = Slang.HandWord

-- The everyday-chat slot words never filter an alias hit (Slang.everydaySlot); "off hand"
-- filters as "offhand" (addHit).
local everydaySlot = Slang.everydaySlot
local rankWords, slangWords, buyerWords = Constants.rankWords, Slang.wordSet, Constants.buyerWords
-- The words a rank word reaches its hit over ("superior bracer deflect", "greater to chest"): gear
-- words and small words, but no everyday slot word ("major head ache, deflect").
local rankReach = { weapon = true, enchant = true, to = true, on = true, ["for"] = true, of = true, a = true, the = true, my = true }
for word in pairs(Slang.wordSet) do
  rankReach[word] = not everydaySlot[word] or nil
end
-- A word after a rank that is no request of its own ("deflect bracer superior pls").
local politeWords = {
  pls = true,
  plz = true,
  please = true,
  pst = true,
  asap = true,
  ty = true,
  thx = true,
  thanks = true,
  anyone = true,
  ["and"] = true,
}
local everydayEnchants, weaponNouns, armorTags = Constants.everydayEnchants, Slang.weaponNouns, Slang.armorTags
-- Weapon words that are no noun; a time ("in 2h") is out of the token buffer before Run.
local handWords = { ["1h"] = true, ["2h"] = true, mh = true, mainhand = true, offhand = true, wep = true, weps = true, wpn = true }
local handSides = { main = true, off = true }
---@type table
local index = nil
-- The index's phraseKeys and phraseWordRange, read once per Run.
---@type table
local phraseKeys = nil
---@type table
local phraseWordRange = nil
local tokenCount = 0
local padded = ""
local tokenAt = {} -- tokenAt[i]: position of token i in padded; [tokenCount + 1]: one past the end

-- Hits (longest only) and their why tokens.
local hits, hitCount, hitLength = {}, 0, 0
local hitWhy, hitWhyCount = {}, 0
PhraseMatch.why, PhraseMatch.whyCount = hitWhy, 0
-- R4 (slot-words spec), per hit h: hitSlot[h] = the slot word right after an alias hit's span,
-- else false; hitAt[h] = the hit's first token; hitWhyFrom[h] = the hitWhy index of its first
-- why token (the filter compacts a dropped hit's why tokens out).
-- hitRank[h] = the rank its recipe must have (RankNear), else false.
local hitSlot, hitAt, hitWhyFrom, hitRank = {}, {}, {}, {}
-- dropped[i] == dropRun: token i lies in a hit R4 or a rank word dropped or in a blocked name,
-- which the typo pass must not revive.
-- The run counter is bumped per Run, so nothing needs clearing.
local dropped, dropRun = {}, 0
PhraseMatch.dropped, PhraseMatch.dropRun = dropped, 0
-- The last token of the blocked names found so far (0: none). A blocked record is the name of a
-- recipe the player knows but does not listen to (Aliases.addBlocked): it is no hit, and it hides
-- the hits inside it, which name another recipe by a part of it. A hit whose rank word none of its
-- recipes has hides those inside it the same way ("iron boots" in "superior green iron boots").
local blockedEnd = 0
-- The first blocked name that is also a live recipe's alias, else nil (Matcher's matchBlockedAlias).
PhraseMatch.blockedAlias = nil
-- The last rank word that kept a hit from naming its recipe, else nil: step 4.4 must not name the
-- recipe either. Not for an enchant, which step 4.4 never names (RefuseSlot).
PhraseMatch.refusedRank = nil
-- The last profession word of the line that is part of a bag's name ("enchanting bag"), else nil. Known once a
-- step has read the line's professions (readNamed).
PhraseMatch.bagAt = nil
-- The slot words of the enchants refused for their rank, by position (RefuseSlot).
local refusedSlots, refusedCount = {}, 0
-- The professions the line names, each once with its first and last token; -1: not read yet (Run
-- resets it, IsForeign reads the line at its first ask).
local namedKeys, namedFirst, namedLast, namedCount = {}, {}, {}, 0
-- hitStamp[record] == hitRun: the record is in hits (a new run starts with each line and
-- with each longer hit), so a repeated hit costs one lookup, not a scan of hits.
local hitStamp, hitRun = {}, 0
-- The lone hit the second-word rule set aside on the last line, else nil: it is the typo
-- pass's companion and counts with its hits (§6.2 item 1).
PhraseMatch.setAside = nil

local NO_INDEX = {} -- Run always sets the real one first

-- New index: drop the hits (records) and the index the last Run kept.
function PhraseMatch.Reset()
  index, hits, hitCount, hitLength = NO_INDEX, {}, 0, 0
  phraseKeys, phraseWordRange = NO_INDEX, NO_INDEX
  hitStamp, PhraseMatch.setAside, PhraseMatch.blockedAlias = {}, nil, nil
end

function PhraseMatch.Begin(newIndex)
  newIndex.phraseIds, newIndex.phraseKeys, newIndex.phraseWordRange = {}, {}, {}
end

-- Files a new record by shape (first word, byte length, word count, last byte), so a chat line
-- position costs one lookup per word count instead of a scan of every record under its first
-- word. phraseWordRange[id] = fewest * KEY_WORDS + most: the fewest and most words of a
-- record with that first word (one number, not two tables).
function PhraseMatch.Add(built, record, firstWord)
  local length, wordCount = #record.phrase, record.wordCount
  if length >= KEY_LENGTHS or wordCount >= KEY_WORDS then
    return -- longer than any chat line
  end
  local range = built.phraseWordRange
  local id = built.phraseIds[firstWord]
  if id == nil then
    id = #range + 1
    built.phraseIds[firstWord], range[id] = id, wordCount * KEY_WORDS + wordCount
  end
  local most = range[id] % KEY_WORDS
  local fewest = (range[id] - most) / KEY_WORDS
  fewest, most = wordCount < fewest and wordCount or fewest, wordCount > most and wordCount or most
  range[id] = fewest * KEY_WORDS + most
  local second = 0 -- byte length of the second word
  if wordCount > 1 then
    local secondEnd = find(record.phrase, " ", #firstWord + 2, true) or length + 1
    second = secondEnd - #firstWord - 2
  end
  local shape = ((id * KEY_LENGTHS + length) * KEY_WORDS + wordCount) * KEY_LENGTHS + second
  local key = shape * KEY_BYTES + byte(record.phrase, length)
  local found = built.phraseKeys[key]
  if found == nil then
    built.phraseKeys[key] = record
  elseif found.phrase then -- a second record of the same shape ("enchant boots ..." / "enchant chest ...")
    built.phraseKeys[key] = { found, record }
  else
    found[#found + 1] = record
  end
end

local function anyBreak(low, high)
  for k = low + 1, high do
    if BreakBefore(k, true) then
      return true
    end
  end
  return false
end

-- Whether the profession word at tokens[i] is the customer's own character ("for my bs alt", "my lvl
-- 70 tailor"), no profession they ask for. Only ownFillers and numbers may stand between: "my cloak
-- enchanter" asks for the enchanter. "my enchant" is the job.
local ownFillers = {
  alt = true,
  alts = true,
  new = true,
  lvl = true,
  level = true,
  main = true,
  other = true,
  little = true,
  low = true,
  lowbie = true,
  baby = true,
  fresh = true,
  second = true,
  ["2nd"] = true,
}

-- The words of a craft, not of who does it. "my ench" is a character, but the job before "on" or a
-- slot ("my ench on bracers").
local jobWords = {
  enchant = true,
  enchants = true,
  enchantment = true,
  enchantments = true,
  enchanting = true,
  tailoring = true,
  blacksmithing = true,
  leatherworking = true,
  jewelcrafting = true,
  alchemy = true,
  engineering = true,
  inscription = true,
}

local function isOwnCharacter(i)
  local after = tokens[i + 1]
  if (after == "alt" or after == "alts" or after == "order" or after == "orders") and BreakBefore(i + 1, true) then
    after = nil
  end
  if after == "order" or after == "orders" or (jobWords[tokens[i]] and after ~= "alt" and after ~= "alts") then
    return false
  end
  local k = i - 1
  local word = tokens[k]
  while word and (ownFillers[word] or tonumber(word)) do
    k = k - 1
    word = tokens[k]
  end
  if tokens[i] == "ench" and (after == "on" or index.enchantSlotWords[after]) and not BreakBefore(i + 1, true) then
    return false
  end
  local isAlt = after == "alt" or after == "alts"
  return (word == "my" or (isAlt and word == "for" and tokens[k - 1] ~= "looking")) and not anyBreak(k, i)
end

-- Whether the profession word at tokens[i] is the "enchantment" or "enchanting" that says which bag is wanted,
-- so the tailor is: "enchantment bag", "enchantment mats bag", "reagent bag enchantment", "bag of the enchantment".
-- "Enchantment, bag" is two thoughts; a hyphen joins. Behind "bag for" it must end the thought or go on with the
-- materials or a count: "bag for enchantment on bracers" asks for the enchant.
local enchantmentWords = { enchantment = true, enchantments = true, enchanting = true }
local bagWords = { bag = true, bags = true }
local matsWords = { reagent = true, reagents = true, mat = true, mats = true, material = true, materials = true }
-- The words before a customer's own mats: "i have all the mats", "with my mats".
local matsLeads = { i = true, have = true, got = true, with = true, my = true, all = true, own = true, the = true }

local function endsBagWish(i)
  local after, k = tokens[i + 1], i + 1
  if after == nil or politeWords[after] or BreakBefore(k, true) then
    return true
  end
  while matsLeads[tokens[k]] do
    k = k + 1
  end
  local what = tokens[k]
  -- "Stuff" and "supplies" are no matsWords, which also name a bag from before it ("enchanting mats bag").
  local isMats = matsWords[what] or what == "stuff" or what == "supplies"
  return (isMats and not anyBreak(i, k)) or find(after, "^%d+g$") ~= nil or find(after, "^x%d%d?$") ~= nil
end

local function isOfBag(i)
  if not enchantmentWords[tokens[i]] then
    return false
  elseif bagWords[tokens[i + 1]] then
    return not BreakBefore(i + 1, true)
  elseif matsWords[tokens[i + 1]] and bagWords[tokens[i + 2]] then
    return not anyBreak(i, i + 2)
  end
  local k = i - 1
  if matsWords[tokens[k - 1]] and bagWords[tokens[k]] then
    return not anyBreak(k - 1, i)
  elseif tokens[k] == "my" or tokens[k] == "the" then
    k = k - 1
  end
  local isLinked = tokens[k] == "of" or (tokens[k] == "for" and endsBagWish(i))
  return isLinked and bagWords[tokens[k - 1]] == true and not anyBreak(k - 1, i)
end

-- Whether "mats" or "reagent" is part of the name of the bag at tokens[i] ("bag for enchantment mats", "reagent
-- bag enchantment"), so any bag for materials may do. "Bag of enchantment, mats ready" and "have mats for
-- enchantment bag" say what the customer has.
local function namesMats(i)
  return (matsWords[tokens[i + 1]] and not BreakBefore(i + 1)) or (matsWords[tokens[i - 2]] and bagWords[tokens[i - 1]])
end

-- The "enchantment" of the last Run's line that names one bag as "enchantment bag" does, else nil. An
-- "enchanting bag" may be any bag for materials.
function PhraseMatch.EnchantmentBagAt()
  for i = 1, tokenCount do
    if tokens[i] ~= "enchanting" and isOfBag(i) and not namesMats(i) then
      return i
    end
  end
  return nil
end

-- ownAt[i] == dropRun: the profession word at tokens[i] asks for no crafter: it is the customer's own
-- character, or part of a bag's name (readNamed).
local ownAt = {}

local function readNamed()
  local professionKeys, words = index.professionKeys, tokens
  namedCount = 0
  for i = 1, tokenCount do
    local key = professionKeys[words[i]]
    if key ~= nil and isOwnCharacter(i) then
      ownAt[i] = dropRun
    elseif key ~= nil and isOfBag(i) then
      ownAt[i], PhraseMatch.bagAt = dropRun, i
    elseif key ~= nil then
      local n = 1
      while n <= namedCount and namedKeys[n] ~= key do
        n = n + 1
      end
      if n > namedCount then
        namedCount = n
        namedKeys[n], namedFirst[n] = key, i
      end
      namedLast[n] = i
    end
  end
end

-- Whether the profession word at tokens[i] of the last Run's line asks for no crafter (ownAt), each word read once.
function PhraseMatch.IsOwnCharacter(i)
  if namedCount < 0 then
    readNamed()
  end
  return ownAt[i] == dropRun
end

-- The first profession the line asks for that words (word -> key) knows, and its word, else nil.
-- For the line of the last Run.
function PhraseMatch.FirstNamed(words)
  if namedCount < 0 then
    readNamed()
  end
  for n = 1, namedCount do
    local token = tokens[namedFirst[n]]
    if words[token] ~= nil then
      return words[token], token
    end
  end
  return nil
end

-- Whether a buyer word in tokens[low..high] starts another request ("LF tailor for bag, LF mongoose").
local function anyBuyer(low, high)
  for k = low, high do
    if buyerWords[tokens[k]] then
      return true
    end
  end
  return false
end

-- Whether the line names professions, none of them one of entries' ("lf enchanter ... armor" and a
-- tailor's armor). A profession word inside the hit itself, tokens first..last, is part of the
-- item's name ("enchanting hat"). An entry without a profession (a session learn) is never foreign.
-- For the line of the last Run.
function PhraseMatch.IsForeign(entries, first, last)
  if namedCount < 0 then
    readNamed()
  end
  local foreign = false
  for n = 1, namedCount do
    local before, after = namedLast[n] < first, namedFirst[n] > last
    local other = (before and anyBuyer(namedLast[n] + 1, first - 1)) or (after and anyBuyer(last + 1, namedFirst[n] - 1))
    if not other and (namedFirst[n] < first or namedLast[n] > last) then
      for k = 1, #entries do
        local prof = entries[k].prof
        if prof == nil or prof == namedKeys[n] then
          return false
        end
      end
      foreign = true
    end
  end
  return foreign
end

-- The rank tokens[k] names, else nil. "in advance" is a way to pay.
local function rankAt(k)
  local token = tokens[k]
  if token == "advance" and (tokens[k - 1] == "in" or tokens[k - 1] == "pay") and not BreakBefore(k, true) then
    return nil
  end
  return rankWords[token]
end
PhraseMatch.RankAt = rankAt

-- Whether the rank word at tokens[k] ranks what follows it, past gear words ("deflect bracer superior
-- mana oil", "deflect greater boots agility"): any word but a polite one, as the next request may be
-- a recipe nobody here knows ("arcanite reaper mighty rage potion"). isGear: the hit is an item, so
-- a gear word alone is a request too ("lionheart helm superior boots"); after an enchant it is the
-- enchant's slot ("speed superior boots").
local function ranksNext(k, isGear)
  if isGear and slangWords[tokens[k + 1]] and not anyBreak(k, k + 1) then
    return true
  end
  local n = k + 1
  while rankReach[tokens[n]] do
    n = n + 1
  end
  local word = tokens[n]
  return word ~= nil and not politeWords[word] and not anyBreak(k, n)
end

-- The rank word that goes with tokens[first..last], else nil: the nearest one before it or, when it
-- ranks nothing of its own, after it, with only rankReach words and no punctuation but a hyphen
-- between ("Superior Bracer - Deflect"; "LF someone superior, deflect bracer" is two thoughts). A
-- span that holds a rank word has its own. The words are read first and BreakBefore, a string
-- search, only once a rank word is reached. isGear: ranksNext. For the line of the last Run.
function PhraseMatch.RankNear(first, last, isGear)
  local before = first - 1
  while rankReach[tokens[before]] do
    before = before - 1
  end
  local after = last + 1
  while rankReach[tokens[after]] do
    after = after + 1
  end
  local rankBefore, rankAfter = rankAt(before), rankAt(after)
  if rankBefore == nil and rankAfter == nil then
    return nil
  end
  for k = first, last do
    if rankWords[tokens[k]] then
      return nil
    end
  end
  if rankBefore and not anyBreak(before, first) then
    return rankBefore
  end
  return rankAfter and not ranksNext(after, isGear) and not anyBreak(last, after) and rankAfter or nil
end

-- The nearest slot word enchants go on from tokens[k] in direction step, over a rank word at k and
-- rankReach words; nil at a break.
local function slotFrom(k, step)
  if rankAt(k) then
    if BreakBefore(step > 0 and k or k + 1, true) then
      return nil
    end
    k = k + step
  end
  while rankReach[tokens[k]] do
    if BreakBefore(step > 0 and k or k + 1, true) then
      return nil
    end
    if index.enchantSlotWords[tokens[k]] then
      return k
    end
    k = k + step
  end
  return nil
end

-- An enchant at tokens[first..last] was refused for its rank: its slot word ("superior deflect
-- bracer"), the one after it or else before it, asks for no gear.
function PhraseMatch.RefuseSlot(first, last)
  local slot = slotFrom(last + 1, 1) or slotFrom(first - 1, -1)
  if slot then
    refusedCount = refusedCount + 1
    refusedSlots[refusedCount] = slot
  end
end

-- Whether RefuseSlot found one on the last Run's line.
function PhraseMatch.HasRefusedSlot()
  return refusedCount > 0
end

-- Takes those slot words out of the token buffer, once step 4.3 has read it: as long, so BreakBefore
-- holds, and not lowercase, so no later step knows them. Marked as dropped: the line still names a
-- want (Matcher's "LF crafter" step).
function PhraseMatch.HideRefusedSlots()
  for k = 1, refusedCount do
    local at = refusedSlots[k]
    tokens[at], dropped[at] = upper(tokens[at]), dropRun
  end
end

local function block(i, length)
  local last = i + length - 1
  for k = i, last do
    dropped[k] = dropRun
  end
  blockedEnd = last > blockedEnd and last or blockedEnd
end

-- The record that names the same thing with the rank in front ("resistance greater cloak" asks for
-- "greater resistance"), else nil: one phraseKeys lookup by that name's shape (PhraseMatch.Add).
local function rankedRecord(record, rank)
  local id, name = index.phraseIds[rank], record.phrase
  if id == nil then
    return nil
  end
  local length, second = #rank + 1 + #name, (find(name, " ", 1, true) or #name + 1) - 1
  local key = id * ID_UNIT + length * LENGTH_UNIT + (record.wordCount + 1) * WORDS_UNIT + second * KEY_BYTES + byte(name, #name)
  local found = phraseKeys[key]
  if found == nil then
    return nil
  end
  for k = 1, found.phrase and 1 or #found do
    local other = found.phrase and found or found[k]
    if find(other.phrase, name, #rank + 2, true) and Candidates.HasRank(index.ranksOf, other, rank) then
      return other
    end
  end
  return nil
end

-- i: the hit's first token, nil for a link name. length: its span in tokens (2 for a join pair).
-- isNew and its inline copy in phrasesAt mirror the two early returns: change all three together.
-- A blocked name is met before every hit inside it (phrasesAt goes left to right, longest first),
-- so a hit that starts now and ends by blockedEnd lies in one.
local function addHit(record, length, why1, why2, i)
  if length < hitLength or (i and i + length <= blockedEnd + 1) then
    return
  end
  if record.blocked then
    if record.entries and PhraseMatch.blockedAlias == nil and not PhraseMatch.IsForeign(record.entries, i, i + length - 1) then
      PhraseMatch.blockedAlias = record
    end
    block(i, length)
    return
  end
  local rank = nil
  if i then -- a link names its recipe whatever the line says
    if not record.full and PhraseMatch.IsForeign(record.entries, i, i + length - 1) then
      return
    end
    local isEnchant = record.entries[1].prof == index.enchantingKey
    rank = PhraseMatch.RankNear(i, i + length - 1, not isEnchant)
    if rank and not Candidates.HasRank(index.ranksOf, record, rank) then
      local ranked = rankedRecord(record, rank)
      if ranked then
        addHit(ranked, length, why1, why2, i)
        return
      end
      if isEnchant then
        PhraseMatch.RefuseSlot(i, i + length - 1)
      else
        PhraseMatch.refusedRank = rank
      end
      block(i, length)
      return
    end
  end
  if length > hitLength then
    hitLength, hitCount, hitWhyCount, hitRun = length, 0, 0, hitRun + 1
  end
  if hitStamp[record] == hitRun then
    return
  end
  hitStamp[record] = hitRun
  hitCount = hitCount + 1
  hits[hitCount] = record
  hitAt[hitCount], hitWhyFrom[hitCount], hitSlot[hitCount], hitRank[hitCount] = i, hitWhyCount + 1, false, rank or false
  -- User ruling 2026-10-24 (R4, bug C26): an alias followed by a slot word is filtered by it.
  -- User ruling 2026-10-25: not by an everyday word ("sim plate back") or across punctuation
  -- ("LF sim plate, back in 5"), which chat does not read as naming the piece.
  -- User ruling 2026-10-25 ("Treat as offhand"): "off hand" there filters as "offhand" does.
  if i and not record.full and i + length <= tokenCount then
    local k = i + length
    local slot = tokens[k]
    if slot == "off" and k < tokenCount and tokens[k + 1] == "hand" then
      slot = HandWord(tokens, k + 1, BreakBefore) or slot
    end
    -- "Mithril rapier bags of gold for tip" names no bag.
    if index.slotsOf[slot] and not everydaySlot[slot] and not BreakBefore(k) and not (bagWords[slot] and OwnBag.Kind(k)) then
      hitSlot[hitCount] = slot
    end
  end
  hitWhyCount = hitWhyCount + 1
  hitWhy[hitWhyCount] = why1
  if why2 then
    hitWhyCount = hitWhyCount + 1
    hitWhy[hitWhyCount] = why2
  end
end

-- Whether addHit may keep record as a hit of length tokens: none shorter than the longest,
-- no record twice. A hit it would drop needs no byte compare.
local function isNew(record, length)
  return length > hitLength or (length == hitLength and hitStamp[record] ~= hitRun)
end

-- Whether padded holds phrase at `at`, given that its first `from - 1` bytes already match
-- (the first word is token i itself). Byte compare: no scan past the first difference.
local function phraseAt(phrase, at, from)
  local offset = at - 1
  for k = from, #phrase do
    if byte(padded, offset + k) ~= byte(phrase, k) then
      return false
    end
  end
  return true
end

-- A record found by its shape when its other bytes match too. One plain find (C) costs less
-- than a byte loop in Lua; a miss scans at most the rest of the line.
local function tryRecord(record, at, wordCount, i)
  local phrase = record.phrase
  if isNew(record, wordCount) and find(padded, phrase, at, true) == at then
    addHit(record, wordCount, phrase, nil, i)
  end
end

-- A joinIndex record (its phrase starts with token and is #token + #right long) that
-- token .. right spells.
local function tryJoin(record, i, token, right)
  local from = #token + 1
  if isNew(record, 2) and phraseAt(record.phrase, tokenAt[i + 1] - from + 1, from) then
    addHit(record, 2, token, right, i)
  end
end

-- Full names and aliases starting at token i (one phraseKeys lookup per word count: the words
-- must span exactly #phrase bytes, so only whole words match), longest first, then the join pair
-- (i, i + 1).
-- id = phraseIds[token], found = joinIndex[token] (Run looks them up: most tokens have neither).
local function phrasesAt(i, token, id, found)
  local right = tokens[i + 1]
  if id then
    local at = tokenAt[i]
    local range = phraseWordRange[id]
    local most = range % KEY_WORDS
    local fewest = (range - most) / KEY_WORDS
    if most > tokenCount - i + 1 then
      most = tokenCount - i + 1
    end
    -- Key terms but the span's: one word has no second-word term. A span of 2+ words holds the
    -- second word, so a second word of 256+ bytes never reaches a key (the limit test comes first).
    -- All terms are integers of magnitude below 2^53, so the sum is exact in any order.
    local oneWord = id * ID_UNIT + (1 - at) * LENGTH_UNIT
    local moreWords = i < tokenCount and oneWord + #right * KEY_BYTES or oneWord
    local lengthUnit, wordsUnit = LENGTH_UNIT, WORDS_UNIT
    local limit = at + KEY_LENGTHS - 1
    local text, positions, keys = padded, tokenAt, phraseKeys
    for wordCount = most, fewest, -1 do
      local stop = positions[i + wordCount] - 2 -- last byte of the span
      local keyed = nil
      if stop < limit then -- else longer than any filed phrase (and the key would spill into the next id)
        local base = wordCount == 1 and oneWord or moreWords
        keyed = keys[base + wordCount * wordsUnit + stop * lengthUnit + byte(text, stop)]
      end
      local phrase = keyed and keyed.phrase
      if phrase then -- tryRecord inline: most shapes hold one record, and most lookups hit
        local new = wordCount > hitLength or (wordCount == hitLength and hitStamp[keyed] ~= hitRun) -- isNew inline
        if new and find(text, phrase, at, true) == at then
          addHit(keyed, wordCount, phrase, nil, i)
        end
      elseif keyed then
        for k = 1, #keyed do
          tryRecord(keyed[k], at, wordCount, i)
        end
      end
    end
  end
  if found and right then
    -- The length check is inline: a short left side ("ca") is shared by many records, and a
    -- call per record would cost more than the check. A list is sorted shortest phrase first,
    -- so the walk stops at the first longer phrase.
    local total = #token + #right
    if found.phrase then
      if #found.phrase == total then
        tryJoin(found, i, token, right)
      end
    else
      for k = 1, #found do
        local length = #found[k].phrase
        if length > total then
          break
        elseif length == total then
          tryJoin(found[k], i, token, right)
        end
      end
    end
  end
end

-- The slot word right behind the lone short name of the last Run's line that says the name is not meant
-- (misfitBehind), so it is no second word for it; 0: none.
local misfitAt = 0

-- Whether the line asks for profession key. For the line of the last Run.
local function isNamed(key)
  if namedCount < 0 then
    readNamed()
  end
  for n = 1, namedCount do
    if namedKeys[n] == key then
      return true
    end
  end
  return false
end

PhraseMatch.IsNamed = isNamed

-- Whether an Enchanting recipe can be what "<its short name> <slot word>" asks for. Something nobody wears
-- ("arcanite helm" and Runed Arcanite Rod) cannot; an enchant cannot on a slot no enchant goes on ("speed belt"),
-- but "haste boots" may want one by its effect. Words.slotClass holds the usual words of the slots with enchants;
-- index.enchantSlotWords has every word of the slots the known ones go on ("tunic", Retail's helms).
local function takesSlot(entry, word)
  if entry.prof ~= index.enchantingKey or index.groupWords[entry.group] then
    return true
  end
  local isEnchant = type(entry.group) == "string" and find(entry.group, "^enchant ") ~= nil
  return isEnchant and (Words.slotClass[word] ~= nil or index.enchantSlotWords[word] == true or weaponNouns[word] == true)
end

-- Whether every recipe of the hit is a rod.
local function isRod(record)
  for n = 1, #record.entries do
    local full = index.recipeRecords[record.entries[n].recipeKey]
    if not (full and find(full.phrase, " rod$")) then
      return false
    end
  end
  return true
end

-- The position of the slot word right behind the one-word hit at tokens[at] when none of its recipes takes that
-- slot, else 0. Not behind punctuation, not an everyday word ("speed, back in 5", "arcane head"), and not
-- "weapon", which an oil goes on, unless the hit is a rod ("arcanite weapon"). A line that asks for Enchanting
-- keeps its recipe.
local function misfitBehind(record, at)
  local k = at + 1
  local word = tokens[k]
  local isPiece = armorTags[word] == "slot" or weaponNouns[word] or bagWords[word]
  if not isPiece or everydaySlot[word] or BreakBefore(k, true) then
    return 0
  elseif (word == "weapon" or word == "weapons") and not isRod(record) then
    return 0
  end
  for n = 1, #record.entries do
    if takesSlot(record.entries[n], word) then
      return 0
    end
  end
  return isNamed(index.enchantingKey) and 0 or k
end

-- → boolean, so two answers compare with ~=.
local function isCompanion(wordIndex, enchantSlotWords, token)
  return (wordIndex[token] ~= nil and not wordGroupsOnly[token]) or enchantSlotWords[token] == true
end

-- Whether a token of the last Run's line is a wordIndex word (except a Slang.wordGroupsOnly
-- one) or an enchant slot word, the companions of §6.2 item 1. "off hand" counts as "offhand".
-- HandWord costs a string search per "hand", so it is asked only when "offhand" and "hand"
-- differ as companions in this index; otherwise either reading gives the same answer. The word at misfitAt is
-- none, also for the typo pass, which would bring the name back.
function PhraseMatch.HasCompanionWord()
  local wordIndex, enchantSlotWords = index.wordIndex, index.enchantSlotWords
  local handDiffers = isCompanion(wordIndex, enchantSlotWords, "offhand") ~= isCompanion(wordIndex, enchantSlotWords, "hand")
  local words = tokens
  for i = 1, tokenCount do
    local token = words[i]
    if handDiffers and token == "hand" then
      token = HandWord(words, i, BreakBefore) or token
    end
    if ((wordIndex[token] and not wordGroupsOnly[token]) or enchantSlotWords[token]) and i ~= misfitAt then
      return true
    end
  end
  return false
end

-- Whether an everyday enchant word (Constants.everydayEnchants), alone in the line, has a second word
-- of its own kind: its recipe's profession ("enchanter fishing"), or a weapon for a weapon enchant.
function PhraseMatch.HasOwnSecondWord(record)
  local kind = everydayEnchants[record.phrase]
  if kind == nil then
    return false
  end
  for k = 1, #record.entries do
    if isNamed(record.entries[k].prof) then
      return true
    end
  end
  for i = 1, kind == "weapon" and tokenCount or 0 do
    if weaponNouns[tokens[i]] or handWords[tokens[i]] or (tokens[i] == "hand" and handSides[tokens[i - 1]] and not BreakBefore(i, true)) then
      return true
    end
  end
  return false
end

-- R4: drops every hit whose slot word (hitSlot) leaves its record no entry, and compacts hits, hitAt,
-- hitSlot, hitRank and hitWhy. A dropped hit's tokens are stamped for the typo pass. The hits all span
-- hitLength tokens (a longer hit resets the list), and only hits from the token loop have a slot.
local function dropFiltered()
  local kept, keptWhy = 0, 0
  for h = 1, hitCount do
    local slot = hitSlot[h]
    if slot and not Candidates.AnyKept(index, hits[h], slot, hitRank[h]) then
      for k = hitAt[h], hitAt[h] + hitLength - 1 do
        dropped[k] = dropRun
      end
    else
      kept = kept + 1
      hits[kept], hitAt[kept], hitSlot[kept], hitRank[kept] = hits[h], hitAt[h], slot, hitRank[h]
      local last = (h < hitCount and hitWhyFrom[h + 1] or hitWhyCount + 1) - 1
      for k = hitWhyFrom[h], last do
        keptWhy = keptWhy + 1
        hitWhy[keptWhy] = hitWhy[k]
      end
    end
  end
  hitCount, hitWhyCount = kept, keptWhy
end

-- A "match" keeps the slot word that filtered a kept hit in its why tokens, once each.
local function addSlotWhy()
  for h = 1, hitCount do
    local slot = hitSlot[h]
    local seen = false
    for g = 1, h - 1 do
      seen = seen or hitSlot[g] == slot
    end
    if slot and not seen then
      hitWhyCount = hitWhyCount + 1
      hitWhy[hitWhyCount] = slot
    end
  end
end

-- padded and tokenAt for the line. Run fills them at the first token that starts a phrase
-- or a join pair, so a line with none pays neither the copy nor the walk.
local function fillSpans()
  padded = " " .. Tokenizer.Normalized() .. " "
  local at = 2 -- position of token 1 in padded
  local words, positions = tokens, tokenAt
  for i = 1, tokenCount do
    positions[i] = at
    at = at + #words[i] + 1
  end
  positions[tokenCount + 1] = at
end

-- Step 4.2 on the tokenized line (Tokenizer buffers). → "match", "set" (several recipes,
-- left in Candidates; PhraseMatch.why[1..whyCount] holds their why tokens) or nil. afterNames
-- (optional) runs once the names are read, before any token is read as a slot word.
function PhraseMatch.Run(newIndex, count, intentToken, afterNames)
  index, tokenCount = newIndex, count
  phraseKeys, phraseWordRange = newIndex.phraseKeys, newIndex.phraseWordRange
  hitCount, hitLength, hitWhyCount, hitRun, blockedEnd = 0, 0, 0, hitRun + 1, 0
  dropRun = dropRun + 1
  PhraseMatch.dropRun, PhraseMatch.setAside = dropRun, nil
  PhraseMatch.blockedAlias, PhraseMatch.refusedRank, PhraseMatch.bagAt, namedCount, refusedCount = nil, nil, nil, -1, 0
  local phraseIds, joinIndex = index.phraseIds, index.joinIndex
  local spans = false
  for i = 1, tokenCount do
    local token = tokens[i]
    local id, found = phraseIds[token], joinIndex[token]
    if id or found then
      if not spans then
        fillSpans()
        spans = true
      end
      phrasesAt(i, token, id, found)
    end
  end
  -- A link name hits by its recipe's spell ID, else as a full name, else by the text after a
  -- "Profession:" prefix; the whole text goes first, so "[Transmute: Arcanite]" keeps its name.
  local linked = false
  local phraseSet, recipeRecords = index.phraseSet, index.recipeRecords
  for k = 1, Tokenizer.linkNameCount do
    local record = recipeRecords[linkIDs[k]] or phraseSet[linkNames[k]] or phraseSet[linkTails[k]]
    if record then
      addHit(record, record.wordCount, record.phrase, nil, nil)
      linked = true
    end
  end
  if afterNames then
    afterNames()
  end
  dropFiltered()
  -- §6.2 item 1: a kind-c alias or a one-word full name matched by one token, alone among the
  -- hits, needs a wordIndex or enchant slot word in the line; otherwise it is set aside (the
  -- typo pass may still pair with it). A join pair covers 2 tokens, and a line with a link-name
  -- hit has either that record as its hit, a longer hit, or two hits: never set aside.
  local lone = hitCount == 1 and hitLength == 1 and not linked
  misfitAt = lone and index.needsSecondWord[hits[1]] and misfitBehind(hits[1], hitAt[1]) or 0
  if lone and index.needsSecondWord[hits[1]] and not PhraseMatch.HasCompanionWord() and not PhraseMatch.HasOwnSecondWord(hits[1]) then
    PhraseMatch.setAside, hitCount, hitWhyCount = hits[1], 0, 0
  end
  PhraseMatch.whyCount = hitWhyCount
  if hitCount == 0 then
    return nil
  end
  Candidates.FromRecords(index, hits, hitCount, hitSlot, hitRank)
  if Candidates.GroupCount() > 1 then
    return "set"
  end
  addSlotWhy()
  Candidates.Item(intentToken)
  Candidates.WhyList(hitWhy, hitWhyCount)
  return "match"
end

-- Whether the words from tokens[i] on spell the phrase of record.
local function isSpelled(record, i)
  local phrase, at = record.phrase, 1
  for k = i, i + record.wordCount - 1 do
    local token = tokens[k]
    if token == nil or find(phrase, token, at, true) ~= at then
      return false
    end
    at = at + #token + 1
  end
  return at == #phrase + 2
end

-- Whether a recipe's name or short name starts at tokens[i], also before Run has read the line: one phraseKeys lookup
-- per word count, as in phrasesAt. "Of" and "big" only start or end parts of names.
function PhraseMatch.StartsName(newIndex, i)
  local id = newIndex.phraseIds[tokens[i]]
  local range = id and newIndex.phraseWordRange[id] or 0
  local most, length, second = range % KEY_WORDS, -1, 0
  local fewest = (range - most) / KEY_WORDS
  for wordCount = 1, most do
    local token = tokens[i + wordCount - 1]
    length = token and length + 1 + #token or KEY_LENGTHS
    if length >= KEY_LENGTHS then
      return false -- the line ends, or no filed phrase is as long
    end
    second = wordCount == 2 and #token or second
    if wordCount >= fewest then
      local key = id * ID_UNIT + length * LENGTH_UNIT + wordCount * WORDS_UNIT + second * KEY_BYTES + byte(token, #token)
      local found = newIndex.phraseKeys[key]
      for n = 1, found and (found.phrase and 1 or #found) or 0 do
        if isSpelled(found.phrase and found or found[n], i) then
          return true
        end
      end
    end
  end
  return false
end

-- Whether the last Run found no recipe but the name of one the player does not listen to.
function PhraseMatch.OnlyBlocked()
  return blockedEnd > 0 and hitCount == 0
end

-- Whether the last Run's "match" is one name written within tokens[first..last], not in a link.
function PhraseMatch.IsWithin(first, last)
  local at = hitCount == 1 and hitAt[1]
  return at and at >= first and at + hitLength - 1 <= last or false
end

-- The last Run's set as a lead for the profession of most of its recipes, once step 4.4 found nothing: that step
-- looks for one recipe that fits every slot word of the line, and "runecloth boots and runecloth gloves" are
-- two. -> whether there is one. Overwrites Candidates.
function PhraseMatch.DecideSet(intentToken)
  Candidates.FromRecords(index, hits, hitCount, hitSlot, hitRank)
  return Candidates.Decide(intentToken, hitWhy, hitWhyCount, nil, 0)
end

ns.PhraseMatch = PhraseMatch
return PhraseMatch
