local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Amounts = ns.CannotMakeAmounts or require("CraftAlert.Model.CannotMakeAmounts")

-- For CannotMake: the small talk of a chat line in the Tokenizer buffers, words and phrases that ask
-- for nothing. Hot path: no table or closure per line.
local CannotMakeTalk = {}

local find = string.find
local tokens, BreakBefore, PercentAfter = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.PercentAfter
local set, price, percent = Words.Set, Amounts.Price, Amounts.Percent

-- Small talk that asks for nothing. Left out because they change what is asked: or, not, but, other,
-- best, have (see possession), service and help (see craftWords in CannotMake).
local filler = set([[a an the for to on in at of with w my me i im i'm u you your is are be can could would will who that which
  do does make craft put someone somebody there around here now atm asap pls plz please thanks ty thx pst pm whisper dm inv hi hello hey
  tip tips tipping pay paying price mats materials provided provide supplied ready crafter crafters it this
  org orgrimmar ogri orgri og sw stormwind ironforge tb uc undercity darnassus darn bluff thunder city enchantment know knows
  normal quick quickly free able enchantress well want wanting anyone anybody any1 yo rdy lmk offer offers offering
  buying lfg searching seeking]])
-- "enchanter who has crusader" asks; "i have crusader" tells, and may offer.
local askers = set("who that you u anyone anybody any1")
local possession = set("have has got own")
local possessed = set("mats materials all my the own") -- "have mats", "own mats"
-- Small talk about mats and money that, beside an item that teaches a recipe, may say that the
-- customer holds or gives the item.
local giving = set("provide provided supplied ready rdy free here want wanting offer offers offering")
local paying = set("tip tips tipping pay paying")
local aboutMats = set("mats materials")
CannotMakeTalk.filler = filler

-- The everyday slot words back, hand and ring (and "come") explain something only in these whole
-- phrases, with no punctuation inside; alone, or with head, hood, vest, hands or feet, they may name
-- a slot, so they keep the alert (.claude/rules/matcher-adjacent-words.md). "how much" and "let me know"
-- are read whole too: "how" or "let" alone may start anything. → tokens used, or nil.
function CannotMakeTalk.ChatPhrase(i)
  local token, second, third = tokens[i], tokens[i + 1], tokens[i + 2]
  local used = nil
  if token == "ring" then
    used = second == "me" and 2
  elseif token == "hand" then
    used = second == "over" and 2
  elseif token == "how" then
    used = second == "much" and 2
  elseif token == "let" then
    used = second == "me" and third == "know" and 3
  elseif token == "come" then
    used = second == "to" and (third == "you" or third == "u") and 3
  elseif token == "back" then
    used = second == "in" and third and find(third, "^%d+m?$") and not PercentAfter(i + 2) and 3
  end
  if not used or BreakBefore(i + 1) or (used == 3 and BreakBefore(i + 2)) then
    return nil
  end
  return used
end

-- "have mats", "who has", "all mats". → tokens used, or nil.
function CannotMakeTalk.PossessionAt(i)
  local token, after = tokens[i], tokens[i + 1]
  if token == "all" then
    return (after == "mats" or after == "materials") and not BreakBefore(i + 1) and 2 or nil
  elseif not possession[token] then
    return nil
  end
  local has = possessed[after] and not BreakBefore(i + 1)
  local asked = token ~= "own" and askers[tokens[i - 1]] and not BreakBefore(i)
  return (has or asked) and 1 or nil
end

-- Whether tokens[i] may say that the customer holds or gives the recipe item of the line. "my mats",
-- "mats ready", "tip 10g" and "who has the" do not. A neighbour behind punctuation or a link is none:
-- in "my [Formula: ...], mats ready" the "my" is the item's.
function CannotMakeTalk.MayGiveItem(i)
  local token = tokens[i]
  local before = not BreakBefore(i) and tokens[i - 1] or nil
  local after = not BreakBefore(i + 1) and tokens[i + 1] or nil
  if possession[token] then
    return after == "the" and not askers[before]
  elseif token == "my" then
    return not (aboutMats[after] or after == "own")
  elseif paying[token] then
    return after == nil or not find(after, "^%d")
  elseif token == "for" then
    return after == "you" or after == "u"
  end
  return giving[token] ~= nil and not aboutMats[before]
end

-- Words at tokens[i] that ask for nothing by themselves, so what "and" or "or" adds comes after them.
-- → tokens used, or nil.
function CannotMakeTalk.AsksNothing(index, i)
  local token = tokens[i]
  if token == nil then
    return nil
  elseif filler[token] or index.intentSet[token] then
    return 1
  end
  return CannotMakeTalk.ChatPhrase(i) or CannotMakeTalk.PossessionAt(i) or price(i) or percent(i)
end

ns.CannotMakeTalk = CannotMakeTalk
return CannotMakeTalk
