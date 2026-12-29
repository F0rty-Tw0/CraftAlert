local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- Differential check on seeded random indexes and lines: step 4.4 in WordGroups
-- (group-level, precomputed) against an entry-level reference that follows the spec text
-- (§6.3 4.4: intersection or, for slot words of different slots, union without the words
-- nobody crafts or uncued ambiguous ones, or the pieces of one armor type (a cloak or bag beside one), the
-- everyday words left out beside one piece, the 6-word cap, profession narrowing, grouping, the profession
-- tie-break; §6.4 ambiguous words and their neighbouring cue words).

local ENCH = 333
local PROFS = { 164, 165, 197, ENCH }
local ORDER = { 333, 164, 197, 165 }
local LOCS = {
  "INVTYPE_WAIST",
  "INVTYPE_FEET",
  "INVTYPE_HAND",
  "INVTYPE_HEAD",
  "INVTYPE_CHEST",
  "INVTYPE_LEGS",
  "INVTYPE_2HWEAPON",
  "INVTYPE_FINGER",
  "INVTYPE_CLOAK",
  "INVTYPE_BAG",
}
local WORDS = {
  "belt",
  "boots",
  "feet",
  "gloves",
  "head",
  "helm",
  "chest",
  "robe",
  "legs",
  "2h",
  "sword",
  "plate",
  "mail",
  "leather",
  "cloth",
  "ring",
  "chesty",
  "lf",
  "x",
  "shield",
  "enchant",
  "ench",
  "boot",
  "shoes",
  "waist",
  "bs",
  "tailor",
  "crafter",
  "for",
  "my",
  "cloak",
  "bag",
  "back",
}
local rand, pick = require("tests.helpers.lcg")(4)

local function entryText(entries, n)
  local parts = {}
  for k = 1, n do
    parts[k] = entries[k].character .. "/" .. tostring(entries[k].recipeKey)
  end
  return table.concat(parts, ",")
end

local function randomItemDb(ns)
  local items = {}
  local itemCount = rand(3, 12)
  for id = 1, itemCount do
    items[1000 + id] = { pick(LOCS), 4, rand(1, 4) }
  end
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      local item = items[itemID]
      if item then
        return itemID, "A", "B", item[1], 0, item[2], item[3]
      end
    end,
  })
  local db = ns.Defaults.Db()
  db.settings.extraSlang = { chesty = "chest", footies = "boots", stompers = "boots", kicks = "boots", girdle = "belt", sash = "belt" }
  for c = 1, rand(1, 4) do
    local recipes = {}
    for k = 1, rand(2, 8) do
      local id = 1000 + rand(1, itemCount)
      local hasItem = rand(1, 5) ~= 1
      recipes[100 + rand(1, 20)] = { name = "Recipe " .. (hasItem and id or ("n" .. k)), prof = pick(PROFS), item = hasItem and id or nil, bind = 1 }
    end
    db.characters["C" .. c .. "-Realm"] = { source = "local", enabled = true, realms = {}, professions = {}, recipes = recipes }
  end
  return db
end

local function isIn(list, word)
  for _, x in ipairs(list) do
    if x == word then
      return true
    end
  end
  return false
end

-- §6.4: a cue word (a craftCueWords word or a profession word) right before or after
-- tokens[i], past cueFillerWords only. The lines hold no punctuation.
local function cuedAt(ns, tokens, i)
  for _, step in ipairs({ -1, 1 }) do
    local k = i + step
    while tokens[k] and isIn(ns.Constants.cueFillerWords, tokens[k]) do
      k = k + step
    end
    local t = tokens[k]
    if t and (isIn(ns.Constants.craftCueWords, t) or ns.ProfessionWords.KeyFor(t, false) ~= nil) then
      return true
    end
  end
  return false
end

-- User ruling 2026-10-24 ("either slot counts"): the word lists of the equip slots, each plus the
-- extraSlang keys whose target it lists (R2).
local function slotLists(Slang, extraSlang)
  local lists = {}
  for _, words in pairs(Slang.slots) do
    local list = { unpack(words) }
    for key, target in pairs(extraSlang) do
      if isIn(words, target) then
        list[#list + 1] = key
      end
    end
    lists[#lists + 1] = list
  end
  return lists
end

-- Whether the counted words (taken) are all slot words and no one slot lists them all, so step
-- 4.4 takes the union of their lists.
local function eitherSlot(lists, taken)
  for word in pairs(taken) do
    local any = false
    for _, words in ipairs(lists) do
      any = any or isIn(words, word)
    end
    if not any then
      return false
    end
  end
  for _, words in ipairs(lists) do
    local all = true
    for word in pairs(taken) do
      all = all and isIn(words, word)
    end
    if all then
      return false
    end
  end
  return true
end

local ARMOR_SLOTS = { "INVTYPE_HEAD", "INVTYPE_CHEST", "INVTYPE_WAIST", "INVTYPE_LEGS", "INVTYPE_FEET", "INVTYPE_HAND" }
local ARMOR_TYPES = { "plate", "mail", "leather", "cloth" }
local ARMOR_FREE = { "INVTYPE_CLOAK", "INVTYPE_BAG" }
local EVERYDAY = { "back", "head", "ring", "hand", "hood", "vest" } -- of WORDS and the group words

-- Whether word names one of the equip slots locs.
local function namesSlot(Slang, lists, locs, word)
  for _, loc in ipairs(locs) do
    for _, words in ipairs(lists) do
      if isIn(words, Slang.slots[loc][1]) and isIn(words, word) then
        return true
      end
    end
  end
  return false
end

-- User ruling 2026-12-27: the counted words are one armor type and slot words, among them pieces
-- (armor slot words, an everyday one only when the union takes it) of different slots. User ruling 2026-12-28,
-- without a 4.2 set: one piece and a cloak or bag are pieces too, the cloak or bag (free) of any type; one piece
-- alone leaves the everyday words the union does not take out of the line. → the type word and the pieces, or nil;
-- the free words; whether everyday words are left out.
local function piecesOf(Slang, lists, order, usable, set)
  local armorType, pieces, found, free, hasFree = nil, {}, {}, {}, false
  for _, word in ipairs(order) do
    local isPart, isSlot = usable[word] or not isIn(EVERYDAY, word), false
    for _, words in ipairs(lists) do
      isSlot = isSlot or isIn(words, word)
    end
    if isIn(ARMOR_TYPES, word) then
      if armorType then
        return nil
      end
      armorType = word
    elseif not isSlot then
      return nil
    elseif isPart and namesSlot(Slang, lists, ARMOR_SLOTS, word) then
      pieces[#pieces + 1], found[word] = word, true
    elseif isPart and namesSlot(Slang, lists, ARMOR_FREE, word) then
      free[word], hasFree = true, true
    end
  end
  if not armorType or #pieces == 0 then
    return nil
  elseif eitherSlot(lists, found) then
    return armorType, pieces, {}
  elseif set ~= nil then
    return nil
  elseif not hasFree then
    return nil, nil, nil, true
  end
  for _, word in ipairs(order) do
    if free[word] then
      pieces[#pieces + 1] = word
    end
  end
  return armorType, pieces, free
end

-- Reference step 4.4 over tokens (and a 4.2 set of entries, or nil). → outcome text,
-- whether the 6-word cap left a word out, and whether a named profession after the first
-- narrowed (the first had no candidate). Last: "beside" or "left out" when a rule of 2026-12-28 decided.
local function reference44(ns, index, tokens, set)
  local wordIndex, Slang = index.wordIndex, ns.Slang
  local first, other, named = nil, nil, {}
  for _, t in ipairs(tokens) do
    if wordIndex[t] and first == nil then
      first = t
    elseif wordIndex[t] and other == nil and t ~= first then
      other = t
    end
    local key = ns.ProfessionWords.KeyFor(t, false)
    if key ~= nil and not isIn(named, key) then
      named[#named + 1] = key -- the named professions in line order
    end
  end
  if isIn(named, ENCH) then
    for k = #named, 1, -1 do
      if named[k] == ENCH then
        table.remove(named, k)
      end
    end
    table.insert(named, 1, ENCH) -- Enchanting before any other
  end
  -- order: the counted words in line order; usable: the ones the union takes (user ruling
  -- 2026-10-24: someone crafts it, and an ambiguous one has a cue word next to it).
  local lists, taken, takenCount, capped, empty, order, usable = {}, {}, 0, false, false, {}, {}
  for i, t in ipairs(tokens) do
    local cued = cuedAt(ns, tokens, i)
    local partnered = set ~= nil or cued or (first ~= nil and first ~= t) or other ~= nil
    local counted = not Slang.ambiguous[t] or partnered
    if (wordIndex[t] or Slang.wordSet[t]) and counted then
      if not taken[t] and takenCount == 6 then
        capped = true
      else
        if not taken[t] then
          taken[t], takenCount = true, takenCount + 1
          order[takenCount] = t
        end
        usable[t] = usable[t] or (wordIndex[t] ~= nil and (cued or not Slang.ambiguous[t]))
        empty = empty or wordIndex[t] == nil
        lists[#lists + 1] = wordIndex[t]
      end
    end
  end
  local union = set == nil and eitherSlot(slotLists(Slang, index.extraSlang), taken)
  local armorType, pieces, free, leavesOut = piecesOf(Slang, slotLists(Slang, index.extraSlang), order, usable, set)
  free = free or {}
  local rule = next(free) and "beside" or nil
  if leavesOut then
    lists, empty = {}, false
    for _, t in ipairs(order) do
      if usable[t] or not isIn(EVERYDAY, t) then
        lists[#lists + 1], empty = wordIndex[t], empty or wordIndex[t] == nil
      else
        rule = "left out"
      end
    end
  end
  local base = set or lists[1]
  if (empty and not union and not pieces) or (base == nil and not union and not pieces) then
    return "nil", capped
  end
  local inAll, skips = {}, false
  if union then
    for _, t in ipairs(order) do
      skips = skips or not usable[t]
      for _, e in ipairs(usable[t] and wordIndex[t] or {}) do
        if not isIn(inAll, e) then
          inAll[#inAll + 1] = e
        end
      end
    end
    base = {}
  end
  if pieces then
    local function add(entries, words)
      for _, e in ipairs(entries) do
        local ofPiece = false
        for _, t in ipairs(words) do
          ofPiece = ofPiece or (wordIndex[t] ~= nil and isIn(wordIndex[t], e))
        end
        if ofPiece and (free[words[1]] or isIn(wordIndex[armorType] or {}, e)) and not isIn(inAll, e) then
          inAll[#inAll + 1] = e
        end
      end
    end
    add(set or {}, pieces)
    for _, t in ipairs(#inAll == 0 and pieces or {}) do
      add(wordIndex[t] or {}, { t })
    end
    base = {}
  end
  for _, e in ipairs(base or {}) do
    local all = true
    for _, list in ipairs(lists) do
      local found = false
      for _, x in ipairs(list) do
        found = found or x == e
      end
      all = all and found
    end
    if all then
      inAll[#inAll + 1] = e
    end
  end
  -- The first named profession that keeps a candidate narrows; none keeps one → nothing.
  local kept, later = #named == 0 and inAll or {}, false
  for n, prof in ipairs(named) do
    for _, e in ipairs(inAll) do
      if e.prof == prof then
        kept[#kept + 1] = e
      end
    end
    if #kept > 0 then
      later = n > 1
      break
    end
  end
  local seen, firstOf = {}, {}
  for _, e in ipairs(kept) do
    if not seen[e.group] then
      seen[e.group] = true
      firstOf[#firstOf + 1] = e
    end
  end
  if #firstOf == 0 then
    return "nil", capped
  elseif #firstOf == 1 and not pieces then
    return "item " .. tostring(firstOf[1].group) .. " " .. entryText(kept, #kept), capped, later, union, skips, nil, rule
  end
  local counts, rank = {}, {}
  for i, key in ipairs(ORDER) do
    rank[key] = i
  end
  for _, e in ipairs(firstOf) do
    counts[e.prof] = (counts[e.prof] or 0) + 1
  end
  local best, bestCount, bestRank = nil, 0, math.huge
  for _, e in ipairs(firstOf) do
    local n, r = counts[e.prof], rank[e.prof] or math.huge
    if n > bestCount or (n == bestCount and r < bestRank) then
      best, bestCount, bestRank = e.prof, n, r
    end
  end
  local entries = {}
  for _, e in ipairs(kept) do
    if e.prof == best then
      entries[#entries + 1] = e
    end
  end
  return "profession " .. tostring(best) .. " " .. entryText(entries, #entries), capped, later, union, skips, pieces, rule
end

local AMBIGUOUS, CUES, GAPS = { "legs", "head", "feet", "ring", "hands" }, { "crafter", "bs", "tailor", "ench" }, { "for", "my", "x", "lf" }
local NAMES = { "bs", "tailor", "lw", "ench" }
local PIECES, BESIDE =
  { "belt", "boots", "gloves", "helm", "robe", "legs" }, { "cloak", "bag", "back", "head", "ring", "vest", "cloak bag", "cloak ring" }

-- A random line: an armor type, one piece and what may stand beside it, in random order, or an ambiguous word and a cue word with 0-2 filler or other words between, 1-4
-- words, or a group's own words in random order with 1-3 random words put in anywhere (so the
-- 6-word cap decides lines that still match), and in some two profession words (so a named
-- profession after the first narrows when the first has no candidate).
local function randomTokens(index, all)
  local tokens = {}
  if rand(1, 6) == 1 then
    tokens = { pick(ARMOR_TYPES), pick(PIECES) }
    for word in string.gmatch(pick(BESIDE), "%S+") do
      table.insert(tokens, rand(1, #tokens + 1), word)
    end
    return tokens
  end
  if rand(1, 5) == 1 then
    tokens = { pick(AMBIGUOUS), pick(CUES) }
    for _ = 1, rand(0, 2) do
      table.insert(tokens, 2, pick(GAPS))
    end
    if rand(1, 2) == 1 then
      tokens[1], tokens[#tokens] = tokens[#tokens], tokens[1]
    end
    return tokens
  end
  if #all == 0 or rand(1, 3) ~= 1 then
    for k = 1, rand(1, 4) do
      tokens[k] = pick(WORDS)
    end
    return tokens
  end
  for word in pairs(index.groupWords[pick(all).group] or {}) do
    tokens[#tokens + 1] = word
  end
  table.sort(tokens)
  for k = #tokens, 2, -1 do
    local j = rand(1, k)
    tokens[k], tokens[j] = tokens[j], tokens[k]
  end
  for _ = 1, rand(1, 3) do
    table.insert(tokens, rand(1, #tokens + 1), pick(WORDS))
  end
  if rand(1, 3) == 1 then
    table.insert(tokens, rand(1, #tokens + 1), pick(NAMES))
    table.insert(tokens, rand(1, #tokens + 1), pick(NAMES))
  end
  return tokens
end

local function testWordGroupsDifferential()
  local ns = Fixture.load()
  local checked, cappedHits, enchantHits, namedHits, laterHits, ambiguousSetHits, ambiguousCueHits = 0, 0, 0, 0, 0, 0, 0
  local unionHits, skipHits, pieceHits, ruleHits = 0, 0, 0, { beside = 0, ["left out"] = 0 }
  for _ = 1, 60 do
    local db = randomItemDb(ns)
    local index = ns.Index.Build(db, db.settings, {
      ownKey = "C1-Realm",
      professionOrder = function()
        return ORDER
      end,
    })
    ns.Matcher.SetIndex(index)
    local all, ids = {}, {}
    for id in pairs(index.itemIndex) do
      ids[#ids + 1] = id
    end
    table.sort(ids) -- pairs() order differs between runtimes; the line sequence must not
    for _, id in ipairs(ids) do
      for _, e in ipairs(index.itemIndex[id]) do
        all[#all + 1] = e
      end
    end
    for _ = 1, 40 do
      local tokens = randomTokens(index, all)
      local set = nil
      if #all > 0 and rand(1, 3) == 1 then
        set = {}
        for _ = 1, rand(1, 4) do
          local e = pick(all)
          local dup = false
          for _, x in ipairs(set) do
            dup = dup or x == e
          end
          if not dup then
            set[#set + 1] = e
          end
        end
        ns.MatchCandidates.FromList(set)
      end
      local got = "nil"
      if ns.WordGroups.Match(index, tokens, #tokens, "lf", set ~= nil, {}, 0) then
        ns.MatchCandidates.Finish()
        local r = ns.MatchCandidates.result
        got = r.kind .. " " .. tostring(r.kind == "item" and r.group or r.prof) .. " " .. entryText(r.entries, r.entryCount)
      end
      local want, capped, later, union, skips, pieces, rule = reference44(ns, index, tokens, set)
      Assert.equal(got, want, table.concat(tokens, " "))
      checked = checked + (got ~= "nil" and 1 or 0)
      cappedHits = cappedHits + ((capped and got ~= "nil") and 1 or 0)
      local enchant, named, ambiguousSet, ambiguousCued = false, false, false, false
      for i, t in ipairs(tokens) do
        local key = ns.ProfessionWords.KeyFor(t, false)
        enchant = enchant or key == ENCH
        named = named or (key ~= nil and key ~= ENCH)
        ambiguousSet = ambiguousSet or (set ~= nil and ns.Slang.ambiguous[t] == true)
        ambiguousCued = ambiguousCued or (set == nil and ns.Slang.ambiguous[t] == true and cuedAt(ns, tokens, i))
      end
      enchantHits = enchantHits + ((enchant and got ~= "nil") and 1 or 0)
      namedHits = namedHits + ((named and not enchant and got ~= "nil") and 1 or 0)
      laterHits = laterHits + ((later and got ~= "nil") and 1 or 0)
      unionHits = unionHits + ((union and got ~= "nil") and 1 or 0)
      pieceHits = pieceHits + ((pieces and got ~= "nil") and 1 or 0)
      if rule and got ~= "nil" then
        ruleHits[rule] = ruleHits[rule] + 1
      end
      skipHits = skipHits + ((skips and got ~= "nil") and 1 or 0)
      ambiguousSetHits = ambiguousSetHits + ((ambiguousSet and got ~= "nil") and 1 or 0)
      ambiguousCueHits = ambiguousCueHits + ((ambiguousCued and got ~= "nil") and 1 or 0)
    end
  end
  -- Each rule decides enough matching lines (570 / 201 / 92 / 79 / 23 / 117 / 104 / 139 /
  -- 97 / 41 / 42 / 95 with this seed).
  Assert.truthy(checked > 150, "lines that match: " .. checked)
  Assert.truthy(cappedHits > 10, "matching lines the 6-word cap decided: " .. cappedHits)
  Assert.truthy(enchantHits > 20, "matching lines with an Enchanting word: " .. enchantHits)
  Assert.truthy(namedHits > 20, "matching lines with another profession word: " .. namedHits)
  Assert.truthy(laterHits > 10, "matching lines a named profession after the first narrowed: " .. laterHits)
  Assert.truthy(unionHits > 10, "matching lines of slot words of different slots: " .. unionHits)
  Assert.truthy(skipHits > 10, "matching union lines that skip a word: " .. skipHits)
  Assert.truthy(pieceHits > 10, "matching lines of pieces of one armor type: " .. pieceHits)
  Assert.truthy(ruleHits.beside > 10, "matching lines of a cloak or bag beside one piece: " .. ruleHits.beside)
  Assert.truthy(ruleHits["left out"] > 10, "matching lines that leave an everyday word out: " .. ruleHits["left out"])
  Assert.truthy(ambiguousSetHits > 8, "matching lines with a 4.2 set and an ambiguous word: " .. ambiguousSetHits)
  Assert.truthy(ambiguousCueHits > 30, "matching lines with an ambiguous word next to a cue word: " .. ambiguousCueHits)
end

return function()
  testWordGroupsDifferential()
  Wow.reset()
end
