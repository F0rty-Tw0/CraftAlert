local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Constants = ns.Constants or require("CraftAlert.Core.Constants")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")

-- Spec §6.2 item 4 and §6.3 step 4.3: enchants found by stat + slot ("+8stam to chest").
-- Build side (inside Index.Build): statSlotIndex[slotWord][statKey] = { entry, ... }, best
-- enchant first. Find is hot path: no table or closure per line.
local StatSlot = {}

local pairs = pairs
local ipairs = ipairs
local type = type
local sub = string.sub
local byte = string.byte
local sort = table.sort
local tonumber = tonumber
local find = string.find
local min, max = math.min, math.max
local BreakBefore, JoinedBefore = Tokenizer.BreakBefore, Tokenizer.JoinedBefore
local rankWords = Constants.rankWords

local DIGIT_0, DIGIT_9 = 48, 57
local DEFAULT_TIER = 3

-- Stat word -> stat key.
StatSlot.statWords = {
  stamina = "stamina",
  stam = "stamina",
  sta = "stamina",
  intellect = "intellect",
  int = "intellect",
  agility = "agility",
  agi = "agility",
  strength = "strength",
  str = "strength",
  spirit = "spirit",
  spi = "spirit",
  defense = "defense",
  def = "defense",
  defence = "defense",
  health = "health",
  hp = "health",
  mana = "mana",
  mp = "mana",
}
local statWords = StatSlot.statWords

-- What an enchant's name calls the defense its text gives. No statWords: only names say it so.
local nameWords = { deflection = "defense", deflect = "defense" }

-- "Will def tip": behind one of these "def" is "definitely", no defense.
local beforeDefinitely = { will = true, ill = true, ["i'll"] = true, ["we'll"] = true, would = true, id = true, ["i'd"] = true }

-- Best enchant order: minor < lesser < (none) < greater < superior < major.
local TIERS = { minor = 1, lesser = 2, greater = 4, superior = 5, major = 6 }

local ranks = {} -- entry -> { tier, name } while a build runs

local slotCache = {} -- Slang is static data, so the merged lists never change

-- Slang.slots lists holding the slot word, merged, without the Slang.wordGroupsOnly words
-- (user ruling 2026-10-22); just the word when none does ("weapon").
local function slotWords(slot)
  if slotCache[slot] then
    return slotCache[slot]
  end
  local words, seen = {}, {}
  for _, list in pairs(Slang.slots) do
    for _, word in ipairs(list) do
      if word == slot then
        for _, other in ipairs(list) do
          if not seen[other] and not Slang.wordGroupsOnly[other] then
            seen[other] = true
            words[#words + 1] = other
          end
        end
      end
    end
  end
  if #words == 0 then
    words[1] = slot
  end
  sort(words)
  slotCache[slot] = words
  return words
end

-- The highest tier word in the name; DEFAULT_TIER when it has none.
local function tierOf(words)
  local tier = nil
  for _, word in ipairs(words) do
    local rank = TIERS[word]
    if rank and (tier == nil or rank > tier) then
      tier = rank
    end
  end
  return tier or DEFAULT_TIER
end

function StatSlot.Begin(index)
  index.statSlotIndex, index.enchantSlotWords = {}, {}
  ranks = {}
end

-- An "enchant <slot> ... <stat>" name (normalized words) adds its entry under every slot
-- word of that slot and every stat in the name. Every "enchant <slot>" name, stat or not,
-- adds the slot words to enchantSlotWords (companions, §6.2 item 1).
function StatSlot.Add(index, name, words, entry)
  if words[1] ~= "enchant" or words[2] == nil then
    return
  end
  for _, slot in ipairs(slotWords(words[2])) do
    index.enchantSlotWords[slot] = true
  end
  for k = 3, #words do
    local stat = statWords[words[k]] or nameWords[words[k]]
    if stat then
      ranks[entry] = { tier = tierOf(words), name = name }
      for _, slot in ipairs(slotWords(words[2])) do
        local byStat = index.statSlotIndex[slot] or {}
        index.statSlotIndex[slot] = byStat
        local list = byStat[stat] or {}
        byStat[stat] = list
        if list[#list] ~= entry then
          list[#list + 1] = entry
        end
      end
    end
  end
end

-- Best enchant first: tier, then numeric recipeKeys before name keys (Classic), the larger
-- number first, then name, then character. Ranking the key type first keeps the order
-- transitive when both kinds of key meet (sort raises "invalid order function" otherwise).
local function better(a, b)
  local ra, rb = ranks[a], ranks[b]
  if ra.tier ~= rb.tier then
    return ra.tier > rb.tier
  end
  local ka, kb = a.recipeKey, b.recipeKey
  local na, nb = type(ka) == "number", type(kb) == "number"
  if na ~= nb then
    return na
  end
  if na and ka ~= kb then
    return ka > kb
  end
  if ra.name ~= rb.name then
    return ra.name < rb.name
  end
  return a.character < b.character
end

-- pause = fn(weight) from Aliases.Build: a comparator can't yield, so it runs between sorts,
-- weighed by the sorted list's length.
function StatSlot.Finish(index, pause)
  for _, byStat in pairs(index.statSlotIndex) do
    for _, list in pairs(byStat) do
      sort(list, better)
      pause(#list)
    end
  end
  ranks = {}
end

-- The stat key of a token that starts with a digit: an "8stam"-style token (digits, then the
-- stat word), else nil.
local function digitStatOf(token)
  -- A byte walk, not find(token, "^%d+"): the pattern matcher costs more per token (§4.4).
  local after = 2
  local b = byte(token, after)
  while b and b >= DIGIT_0 and b <= DIGIT_9 do
    after = after + 1
    b = byte(token, after)
  end
  if b == nil then
    return nil -- all digits: no stat word left
  end
  return statWords[sub(token, after)]
end

-- Per-line buffers of Find: the line's stat keys in line order, each with the position of its token, and
-- the slot tables already tried (stamped, weak keys). Every distinct key is there; more than MAX_REPEATS
-- repeats are left out, which bounds the cost.
local MAX_REPEATS = 4
local MAX_SLOTS = 8 -- the slot words asked for the stat beside them: no request has more
local lineKeys, lineKeyAt, lineKeyCount = {}, {}, 0
local triedStamp = setmetatable({}, { __mode = "k" })
local stamp = 0
-- What fits refused: refusedSlot[slot table] == stamp, refusedKey[k] == stamp for lineKeys[k].
local refusedSlot, refusedKey = setmetatable({}, { __mode = "k" }), {}
-- The last digit-led token and its stat key (nil: none): chat repeats such a token ("1x"),
-- and statWords never changes, so the key holds across lines.
local digitToken, digitKey = nil, nil

local function collectStatKeys(tokens, count)
  lineKeyCount = 0
  local repeats = 0
  for j = 1, count do
    -- A stat key for the token, also for "8stam"-style tokens. Inline, not a call per token:
    -- most tokens are no stat word and start with a letter.
    local token = tokens[j]
    local key = statWords[token]
    if key == nil then
      if token == digitToken then
        key = digitKey
      elseif token ~= "1h" and token ~= "2h" then -- hand words, no stat: spares a line full of both the calls
        local first = byte(token, 1)
        if first >= DIGIT_0 and first <= DIGIT_9 then
          key = digitStatOf(token)
          digitToken, digitKey = token, key
        end
      end
    end
    if key and not (token == "def" and beforeDefinitely[tokens[j - 1]] and not BreakBefore(j)) then
      local k = 1
      while k <= lineKeyCount and lineKeys[k] ~= key do
        k = k + 1
      end
      local isKnown = k <= lineKeyCount
      if isKnown then
        repeats = repeats + 1
      end
      if not isKnown or repeats <= MAX_REPEATS then
        lineKeyCount = lineKeyCount + 1
        lineKeys[lineKeyCount], lineKeyAt[lineKeyCount] = key, j
      end
    end
  end
  return lineKeyCount
end

-- What may stand between a slot and the stat beside it: "superior agility to my bracers", "bracers - greater agility".
local links = { to = true, on = true, onto = true, ["for"] = true, of = true, the = true, my = true, a = true, enchant = true }

-- The place in lineKeys of the stat beside the slot at tokens[i] in direction step, else nil. Not across
-- punctuation ("cloak + agility bracers") but a hyphen or the sign of an amount ("bracers +15 agility").
local function besideAt(tokens, i, step)
  local at = i + step
  while links[tokens[at]] or rankWords[tokens[at]] or tonumber(tokens[at]) do
    at = at + step
  end
  for k = 1, lineKeyCount do
    if lineKeyAt[k] == at then
      for gap = min(i, at) + 1, max(i, at) do
        if BreakBefore(gap, true) and not (find(tokens[gap], "^%d") and JoinedBefore(gap)) then
          return nil
        end
      end
      return k
    end
  end
  return nil
end

-- Whether fits takes the slot table with the stat at lineKeys[k]. A pair without entries is no refusal.
local function tryPair(byStat, k, fits)
  local list = byStat[lineKeys[k]]
  if list == nil then
    return false
  elseif fits(list, lineKeyAt[k]) then
    return true
  end
  refusedSlot[byStat], refusedKey[k] = stamp, stamp
  return false
end

-- Step 4.3: the first pair of a slot word and a stat word with entries that fits(list, statAt) takes, statAt
-- being the stat token's position. The pairs that stand side by side go first: "cloak and agility bracers"
-- asks for the bracers. Then every slot with every stat, but no two that were both refused in a pair of their
-- own ("greater agility bracer and superior agility cloak" asks for no superior agility bracer).
-- → the slot token and the stat token's position; nil when none.
-- The first slot word with entries is found first: most lines have none, and then no token's stat key (a byte
-- read per token) is read at all.
function StatSlot.Find(index, tokens, count, fits)
  local statSlotIndex = index.statSlotIndex
  local from = 1
  while from <= count and statSlotIndex[tokens[from]] == nil do
    from = from + 1
  end
  if from > count or collectStatKeys(tokens, count) == 0 then
    return nil
  end
  stamp = stamp + 1
  local slots = 0
  for i = from, count do
    local byStat = statSlotIndex[tokens[i]]
    if byStat then
      for step = -1, 1, 2 do
        local k = besideAt(tokens, i, step)
        if k and tryPair(byStat, k, fits) then
          return tokens[i], lineKeyAt[k]
        end
      end
      slots = slots + 1
      if slots == MAX_SLOTS then
        break
      end
    end
  end
  for i = from, count do
    local byStat = statSlotIndex[tokens[i]]
    if byStat and triedStamp[byStat] ~= stamp then
      triedStamp[byStat] = stamp
      for k = 1, lineKeyCount do
        local isRefused = refusedSlot[byStat] == stamp and refusedKey[k] == stamp
        if not isRefused and tryPair(byStat, k, fits) then
          return tokens[i], lineKeyAt[k]
        end
      end
    end
  end
  return nil
end

ns.StatSlot = StatSlot
return StatSlot
