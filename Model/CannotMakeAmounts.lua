local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")

-- For CannotMake and EnchantAsk: reads the numbers of a chat line in the Tokenizer buffers: a price, the hand of
-- "1 hand", a percentage, and an amount with its stat. It only says what stands there; the
-- caller decides what it means for the line. Hot path: no table or closure per line.
local CannotMakeAmounts = {}

local tonumber = tonumber
local sub, find = string.sub, string.find
local tokens, BreakBefore, JoinedBefore = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.JoinedBefore
local OpenBefore, PercentAfter, HyphenBefore = Tokenizer.OpenBefore, Tokenizer.PercentAfter, Tokenizer.HyphenBefore
local OrMoreAfter, PlusAfter = Tokenizer.OrMoreAfter, Tokenizer.PlusAfter
local set, handSide, handWord = Words.Set, Words.handSide, Words.handWord
local canon, family, schools = Words.canon, Words.family, Words.schools

local priceWords = set("tip tips tipping pay paying price in at")
local money = set("g gold s silver c copper")
local afterSpell = set("power damage dmg")
local afterHealing = set("power spells")
local resWords = set("res resist resists resistance resistances")

-- "1 hand", "off-hand": the slot class of the pair at tokens[i], or nil.
function CannotMakeAmounts.HandPair(i)
  local side = handSide[tokens[i]]
  return side and handWord[tokens[i + 1]] and not BreakBefore(i + 1, true) and side or nil
end

-- The stat named at tokens[i]. → family or nil, tokens used.
local function statAt(i)
  local token, after = tokens[i], tokens[i + 1]
  if token == nil then
    return nil, 0
  end
  local stat = (token == "spell" and afterSpell[after] and "sp")
    or (token == "all" and after == "stats" and "stats")
    or (token == "healing" and afterHealing[after] and "healing")
    or (resWords[after] and (schools[token] or (token == "all" and "resistance")))
  if stat and not BreakBefore(i + 1) then
    return stat, 2
  end
  return family[canon[token] or token], 1
end

-- Whether the "+" in "16+sp" and "16 + sp" joins the number at tokens[i] to the stat behind it. In "sp 16+int"
-- the number belongs to the stat before it.
local function joinsStat(i)
  return PlusAfter(i) and not (i > 1 and statAt(i - 1) and JoinedBefore(i) and not OrMoreAfter(i))
end

-- The stat of the number at tokens[i]: in the same word ("30sp") or right after it ("30 spell
-- power", "30+ sp"). plusJoins: "30+sp" counts too. → family or nil, tokens used after the number's own.
local function statOf(i, unit, plusJoins)
  if unit == "spell" then -- "30spell power"
    return afterSpell[tokens[i + 1]] and not BreakBefore(i + 1) and "sp" or nil, 1
  elseif unit ~= "" then
    return family[canon[unit] or unit], 0
  elseif BreakBefore(i + 1) and not (plusJoins and joinsStat or OrMoreAfter)(i) then
    return nil, 0
  end
  return statAt(i + 1)
end

-- "5g", "5 gold": a price with its unit. → tokens used, or nil.
function CannotMakeAmounts.Price(i)
  local _, last = find(tokens[i], "^%d+")
  local unit = last and sub(tokens[i], last + 1)
  if money[unit] then
    return 1
  end
  return unit == "" and money[tokens[i + 1]] and not BreakBefore(i + 1) and 2 or nil
end

-- Whether tokens[k] ends a price: "5g", "5 gold", or the bare number of "tip 5".
function CannotMakeAmounts.EndsPrice(k)
  if CannotMakeAmounts.Price(k) == 1 or (k > 1 and CannotMakeAmounts.Price(k - 1) == 2) then
    return true
  end
  return k > 1 and priceWords[tokens[k - 1]] ~= nil and tonumber(tokens[k]) ~= nil
end

-- Whether the number at tokens[i] stands alone: no price without its unit ("tip 30 ..."), and no
-- part of "1/30" or "~30". "w/30sp" is fine.
local function standsAlone(i)
  if priceWords[tokens[i - 1]] and not BreakBefore(i, true) then
    return false
  end
  return OpenBefore(i) or tokens[i - 1] == "w"
end

-- "1%". CannotMake compares it with the wants once the whole line is read. After a hyphen it may be a
-- minus: "-2% threat" asks for Cloak - Subtlety, not for Gloves - Threat (+2%). → tokens used, or nil.
function CannotMakeAmounts.Percent(i)
  return PercentAfter(i) and not HyphenBefore(i) and standsAlone(i) and 1 or nil
end

local function numberThenStat(i, plusJoins)
  local token = tokens[i]
  local _, last = find(token, "^%d+")
  if not last or not standsAlone(i) then
    return nil
  end
  local stat, used = statOf(i, sub(token, last + 1), plusJoins)
  if not stat then
    return nil
  end
  return 1 + used, stat, tonumber(sub(token, 1, last))
end

-- "30 sp", "30sp": a number with its stat right after it. Any other token is no amount, so the caller
-- need not look first. → tokens used, family, amount; or nil.
function CannotMakeAmounts.NumberThenStat(i)
  return numberThenStat(i, false)
end

-- The same with "16+sp" and "16 + sp". Only for EnchantAsk: CannotMake must keep reading these as unclear, or
-- it would silence a request for "7+agi".
function CannotMakeAmounts.AskedNumberThenStat(i)
  return numberThenStat(i, true)
end

-- "spell power +30": a stat with its number right after it. A number with a unit, a stat or a hand
-- word of its own belongs to that instead, and "sp 30%" is no amount. → tokens used, family, amount; or nil.
function CannotMakeAmounts.StatThenNumber(i)
  local stat, used = statAt(i)
  local at = i + used
  local digits = stat and tokens[at]
  if not digits or not find(digits, "^%d+$") or not JoinedBefore(at) or PercentAfter(at) then
    return nil
  end
  local after = tokens[at + 1]
  if after and not BreakBefore(at + 1) and (money[after] or statAt(at + 1) or handWord[after]) then
    return nil
  end
  return used + 1, stat, tonumber(digits)
end

ns.CannotMakeAmounts = CannotMakeAmounts
return CannotMakeAmounts
