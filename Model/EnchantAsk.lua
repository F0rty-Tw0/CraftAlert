local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Amounts = ns.CannotMakeAmounts or require("CraftAlert.Model.CannotMakeAmounts")
local Talk = ns.CannotMakeTalk or require("CraftAlert.Model.CannotMakeTalk")

-- Forever: enchants asked for by amount, stat and slot ("LF 16sp bracer", "LF 70 armor cloak"). Players
-- write the amount of the effect text, which no recipe name holds, so without this step the slot word
-- alone went to the tailor (user complaint 2026-12-28).
-- Build side: Given, for CannotMakeLookup. Hot path: Find and EndsAt read the Tokenizer buffers; no
-- table or closure per line.
local EnchantAsk = {}

local ipairs, pairs, tonumber = ipairs, pairs, tonumber
local byte, find, gsub, lower, match = string.byte, string.find, string.gsub, string.lower, string.match
local max = math.max
local tokens, BreakBefore, JoinedBefore = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.JoinedBefore
local set, slotClass, handSide, family, canon = Words.Set, Words.slotClass, Words.handSide, Words.family, Words.canon
local HandPair, NumberThenStat, StatThenNumber = Amounts.HandPair, Amounts.NumberThenStat, Amounts.StatThenNumber
local filler = Talk.filler

local ENCHANTING = Words.ENCHANTING
local MAX_SLOTS = 8 -- the slot words read per line: a longer list is no clear want, and this bounds the cost
local MIN_AMOUNT = 3 -- "2 healing gloves" may be two pairs, so a smaller number needs an enchant that gives it

-- The slots each stat has enchants for, known here or not, on Forever or in the original game: customers
-- also ask for those that Forever lacks ("100 mana chest"). "weapon" stands for one- and two-handers.
local slotsOf = {
  sp = set("bracer gloves weapon shield necklace"),
  healing = set("bracer gloves weapon shield necklace"),
  armor = set("cloak shield"),
  defense = set("bracer cloak shield necklace"),
  stamina = set("boots bracer chest shield"),
  intellect = set("bracer chest weapon offhand"),
  agility = set("boots bracer cloak gloves weapon necklace"),
  strength = set("bracer gloves weapon necklace"),
  spirit = set("boots bracer weapon shield offhand"),
  stats = set("chest"),
  mana = set("chest"),
  health = set("chest"),
  mp5 = set("bracer"),
  resistance = set("cloak"),
  ["fire resistance"] = set("cloak"),
  ["nature resistance"] = set("cloak"),
  ["shadow resistance"] = set("cloak"),
  ["arcane resistance"] = set("cloak"),
  ["frost resistance"] = set("cloak shield"),
  threat = set("cloak gloves"),
  dodge = set("cloak"),
  stealth = set("cloak"),
  herbalism = set("gloves"),
  mining = set("gloves"),
  skinning = set("gloves"),
}
-- Stat words that name an enchant without a number. Any other stat may then describe gear ("LF healing gloves").
local bareStats = { mp5 = "mp5", threat = "threat", subtlety = "threat", dodge = "dodge", stealth = "stealth" }
-- The words of a stat of two words ("spell power", "fire res").
local firstWords = set("spell all fire nature frost shadow arcane")
local lastWords = set("power damage dmg spells stats res resist resists resistance resistances")
-- One lookup per token of a line: the words a stat may start or end with, and the words slotAt reads.
local startsStat, endsStat, slotWords = {}, {}, {}
for word in pairs(firstWords) do
  startsStat[word] = true
end
for word in pairs(lastWords) do
  endsStat[word] = true
end
for _, words in ipairs({ family, canon }) do
  for word in pairs(words) do
    if family[canon[word] or word] then
      startsStat[word], endsStat[word] = true, true
    end
  end
end
for _, words in ipairs({ slotClass, handSide }) do
  for word in pairs(words) do
    slotWords[word] = true
  end
end
-- What may stand between an amount and its slot ("16 sp enchant on my bracer"). Any other word may start
-- another thought or name another slot ("30 sp helm and gloves").
local reach = set("to on onto for of a an the my your enchant enchants enchantment ench")
-- "20 healing potions" after a slot word is no enchant.
local goods = set("potion potions pot pots elixir elixirs oil oils kit kits")
-- Slot words that name gear as often as an enchant: a lead for them needs an enchant that gives the amount.
local gearWords = set("robe")
-- Weapon kinds are gear of a smith; only "weapon" and the hand words name the slot.
local weaponNouns = Slang.weaponNouns

-- The last ask Find returned: its tokens, and the slot's.
EnchantAsk.first, EnchantAsk.last, EnchantAsk.slotFirst, EnchantAsk.slotLast = 0, 0, 0, 0

-- "14 to all resistances", "resistance to fire by 10", "12 Fire Resistance", "4 mana every 5 seconds".
-- text: in small letters. fn(stat, amount).
local function eachMore(text, fn)
  local function note(stat, n)
    if n then
      fn(stat, tonumber(n))
    end
  end
  if find(text, " mana ", 1, true) then
    note("mp5", match(text, "(%d+) mana every") or match(text, "(%d+) mana per"))
  end
  if not find(text, "resist", 1, true) then
    return -- most texts: spares the searches below
  end
  note("resistance", match(text, "(%d+) to all resistances") or match(text, "resistance to all schools of magic by (%d+)"))
  for school, stat in pairs(Words.schools) do
    note(stat, match(text, "(%d+) " .. school .. " resistance") or match(text, "resistance to " .. school .. " by (%d+)"))
  end
end

-- What the known enchants give, for the build of CannotMakeLookup. known: CannotMakeKnown.Read's list;
-- texts: [recipeID] = effect text. → [stat][recipe slot] = { [amount] = recipeID, best = recipeID, most = amount }.
-- An enchant that only sometimes works ("often when ...") gives no stat, and one with healing in its name
-- answers no request for spell power (the user's rule, 2026-12-27).
function EnchantAsk.Given(known, texts, pause)
  local given = {}
  for _, row in ipairs(known) do
    local slot, suffix = nil, nil
    if row.prof == ENCHANTING then
      slot, suffix = Words.EnchantParts(row.name)
    end
    local text = slot and texts and texts[row.id]
    if text and slot and suffix and Words.IsLoaded(text) and not find(text, "often", 1, true) and not find(text, "chance", 1, true) then
      local heals = find(suffix, "healing", 1, true) ~= nil
      local function note(stat, n)
        if heals and stat == "sp" then
          return
        end
        local bySlot = given[stat] or {}
        local ids = bySlot[slot] or { most = 0 }
        given[stat], bySlot[slot] = bySlot, ids
        ids[n] = max(ids[n] or 0, row.id) -- two of one amount: the same one on every build
        if n >= ids.most then
          ids.most, ids.best = n, ids[n]
        end
      end
      text = gsub(lower(text), "2h weapon", "weapon") -- its 2 is no amount
      Words.EachStrict(text, note)
      eachMore(text, note)
    end
    pause()
  end
  return given
end

-- "digits" for "16", "unit" for "16sp"; nil for a word, for the hand words "1h" and "2h", and for the
-- "1H" and "2H" that Matcher leaves for a time.
local function numberKind(token)
  local first = token and byte(token, 1)
  if not first or first < 48 or first > 57 or slotClass[token] or byte(token, -1) == 72 then
    return nil
  end
  return tonumber(token) and "digits" or "unit"
end

-- The amount that ends at tokens[k]: "16sp", "16 spell power", "sp 16", or a stat that needs none
-- ("dodge"). → its first token, stat, amount or nil; or nil. Here and in amountStartingAt the word tables
-- are asked first: the readers of Amounts search the line, too slow for every "1h" of a long line.
local function amountEndingAt(k)
  local token = tokens[k]
  if token == nil then
    return nil
  end
  local kind = numberKind(token)
  if kind == "unit" then
    local used, stat, n = NumberThenStat(k)
    return used == 1 and k or nil, stat, n
  end
  local isDigits = kind == "digits"
  if isDigits or endsStat[token] then
    for i = k - 1, max(1, k - 2), -1 do
      local used, stat, n = nil, nil, nil
      if not isDigits and numberKind(tokens[i]) then
        used, stat, n = NumberThenStat(i)
      elseif isDigits and startsStat[tokens[i]] then
        used, stat, n = StatThenNumber(i)
      end
      if used and i + used - 1 == k then
        return i, stat, n
      end
    end
  end
  return bareStats[token] and k or nil, bareStats[token], nil
end

-- The amount that starts at tokens[k]. → its last token, stat, amount or nil; or nil.
local function amountStartingAt(k)
  local token = tokens[k]
  if token == nil then
    return nil
  end
  local kind, after = numberKind(token), tokens[k + 1]
  local used, stat, n = nil, nil, nil
  if kind == "unit" or (kind == "digits" and startsStat[after]) then
    used, stat, n = NumberThenStat(k)
  elseif not kind and startsStat[token] then
    used, stat, n = StatThenNumber(k)
  end
  if not used then
    used, stat = 1, bareStats[token]
  end
  local last = k + used - 1
  if stat == nil or goods[tokens[last + 1]] then
    return nil
  end
  return last, stat, n
end

-- Whether an amount with its stat ends at tokens[k] ("65 sp for 2h").
function EnchantAsk.EndsAt(k)
  return amountEndingAt(k) ~= nil
end

-- Whether tokens[low..high] read as one thought: spaces, a hyphen, a "+" or a ":" between them.
local function isJoined(low, high)
  for k = low + 1, high do
    if BreakBefore(k, true) and not JoinedBefore(k) then
      return false
    end
  end
  return true
end

-- "1h" or "2h" when a hand word touches the "weapon" at tokens[k] ("2h weapon", "weapon 2h").
local function handBeside(k)
  local before, after = slotClass[tokens[k - 1]], slotClass[tokens[k + 1]]
  if (before == "1h" or before == "2h") and not weaponNouns[tokens[k - 1]] and not BreakBefore(k, true) then
    return before
  elseif (after == "1h" or after == "2h") and not weaponNouns[tokens[k + 1]] and not BreakBefore(k + 1, true) then
    return after
  end
  return k > 2 and not BreakBefore(k, true) and HandPair(k - 2) or HandPair(k + 1)
end

-- The slot class named at tokens[k] and its last token; or nil. The everyday slot words (back, hand,
-- head) are none: Words.slotClass leaves them out.
local function slotAt(k)
  local token = tokens[k]
  local class = slotClass[token]
  if class == nil then
    class = handSide[token] and HandPair(k)
    return class or nil, k + 1
  elseif class == "weapon" then
    return handBeside(k) or class, k
  end
  return not weaponNouns[token] and class or nil, k
end

-- The ask for the slot at tokens[first..last]: the amount before it, else the one after it.
-- → first token, last token, stat, amount or nil, whether it stands after the slot; or nil.
local function askFor(first, last)
  local k = first - 1
  while reach[tokens[k]] do
    k = k - 1
  end
  local from, stat, n = amountEndingAt(k)
  if from and isJoined(k, first) then
    return from, k, stat, n, false
  end
  k = last + 1
  while reach[tokens[k]] do
    k = k + 1
  end
  local to
  to, stat, n = amountStartingAt(k)
  if to and isJoined(last, k) then
    return k, to, stat, n, true
  end
  return nil
end

-- The recipe among bySlot (Given's [stat]) under key, an amount or "best", for a slot class. "Enchant
-- Weapon" goes on two-handers too; a one-hander takes nothing else.
local function recipeFor(bySlot, class, key)
  local own = bySlot[class == "1h" and "weapon" or class]
  local id = own and own[key]
  if id == nil and class == "2h" then
    own = bySlot.weapon
    id = own and own[key]
  end
  return id
end

-- The entries of the enchant asked for, or nil. key: see recipeFor.
local function entriesFor(index, stat, class, key)
  local lookup = index.cannot
  local bySlot = lookup and lookup.given[stat]
  if not bySlot or key == nil then
    return nil
  end
  local id = recipeFor(bySlot, class, key)
  if id == nil and class == "weapon" and key ~= "best" then
    id = recipeFor(bySlot, "2h", key) -- "65sp to my weapon": only a two-hander takes that much
  end
  local record = id and index.recipeRecords[id] -- nil: a recipe the index leaves out (unbound)
  return record and record.entries or nil
end

-- Whether the word before the slot at tokens[k] leaves it a plain slot. Another word may make it an item
-- nobody here knows ("shadowy gloves 20 sp").
local function isPlainSlot(index, k)
  local before = tokens[k - 1]
  return before == nil
    or reach[before]
    or filler[before]
    or index.intentSet[before]
    or index.professionWords[before] ~= nil
    or slotClass[before] ~= nil
    or BreakBefore(k)
end

-- Whether an ask that no known enchant gives exactly is still one for an enchant, not for gear.
local function isClear(index, class, stat, n, isAfter)
  if (n and n < MIN_AMOUNT) or gearWords[tokens[EnchantAsk.slotFirst]] then
    return false
  elseif Tokenizer.itemCount > 0 or Tokenizer.linkNameCount > 0 then
    return false
  elseif isAfter and not isPlainSlot(index, EnchantAsk.slotFirst) then
    return false
  end
  local slots = slotsOf[stat]
  return slots ~= nil and slots[(class == "1h" or class == "2h") and "weapon" or class] == true
end

local function setAsk(first, last, slotFirst, slotLast)
  EnchantAsk.first, EnchantAsk.last = first, last
  EnchantAsk.slotFirst, EnchantAsk.slotLast = slotFirst, slotLast
end

-- The enchant the line asks for by amount, stat and slot, with its tokens in EnchantAsk.first..slotLast.
-- → "exact" and the entries of the known enchant that gives the amount; else "near" for the first ask that
-- is clear, with the entries of the best known enchant of that stat and slot, or nil when nobody knows one;
-- else nil. An armor type before the slot ("cloth bracer") keeps it gear.
function EnchantAsk.Find(index, count)
  if not index.readsAmounts then
    return nil
  end
  local slots, isNear, best = 0, false, nil
  local nearFirst, nearLast, nearSlot, nearSlotLast
  for k = 1, count do
    local token = tokens[k]
    if slotWords[token] then
      slots = slots + 1
      local class, slotLast = slotAt(k)
      local first, last, stat, n, isAfter = nil, nil, nil, nil, nil
      if class and index.armorTags[tokens[k - 1]] ~= "type" then
        first, last, stat, n, isAfter = askFor(k, slotLast)
      end
      if first then
        setAsk(first, last, k, slotLast)
        local entries = entriesFor(index, stat, class, n)
        if entries then
          return "exact", entries
        elseif not isNear and isClear(index, class, stat, n, isAfter) then
          isNear, best = true, entriesFor(index, stat, class, "best")
          nearFirst, nearLast, nearSlot, nearSlotLast = first, last, k, slotLast
        end
      end
      if slots == MAX_SLOTS then
        break
      end
    end
  end
  if not isNear then
    return nil
  end
  setAsk(nearFirst, nearLast, nearSlot, nearSlotLast)
  return "near", best
end

ns.EnchantAsk = EnchantAsk
return EnchantAsk
