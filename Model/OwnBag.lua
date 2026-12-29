local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")

-- Whether a "bag" of a chat line is the customer's own or their pay, and no wanted piece: "in my linen bag", "mats in
-- bags", "my bags are full", "bags full of mats", "tip a bag". Hot path: reads the Tokenizer buffers, no table or
-- closure per line.
local OwnBag = {}

local tokens, BreakBefore, JoinedBefore = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.JoinedBefore
local set, byte, find = Words.Set, string.byte, string.find

local articles = set("a an the")
-- "My bags" are the customer's own only behind one of the first, before one of the second or as the pay: "in my linen
-- bag", "my bags are full", "my bags have the mats". Any other may be one to be made: "get my bag made", "craft me my
-- bags".
local bagHolders, bagStates = set("in on from inside"), set("is are r full")
local beWords, holdWords = set("is are r"), set("have has")
local bagMaterials = set("linen wool woolen silk mageweave runecloth netherweave frostweave mooncloth felcloth")
-- "Mats in bags", "got it all in the bag", "mats on me in bags": what is kept in a bag. "Interested in bags" and
-- "skilled in bags" want one.
local keptThere = set([[mats mat materials material reagents reagent shards stuff everything all it them ready already are is
  tip tips payment bar bars ore ores ingots me]])
local payFill = set("gold silver money coin coins cash") -- "bags of gold for tip"
-- "Tip a bag", "pay with my bags": the bag is the pay. To "trade" or "give" one may be the wish itself.
local payWords, swapWords = set("pay paying tip tipping"), set("trade trading give giving")
-- "Will pay a bag crafter" is no pay in bags.
local crafterWords = set("crafter maker tailor")
-- "Have bags too", "i got bags": what the customer has, at the start of a thought or behind one of the second.
local haveWords, writers = set("have got"), set("i we ive")
-- "I have bag mats": what the customer has is for a bag to be made.
local bagNeeds = set("mat mats material materials reagent reagents recipe recipes pattern patterns")
-- What stands for the new bag in "my bag is full, need a new one", unless one of the second follows: "one more tank",
-- "one sec", "a better group". "Need 14 slot" names it too.
local newBag = set("one ones another bigger larger more some new better upgrade")
local otherThings = set([[more sec secs second seconds min mins minute minutes moment time tank tanks healer healers heal heals
  dps player players people person guy guys spot spots group party guild raid dungeon run help lfm lfg]])
local slotWords = set("slot slots slotter slotters")
-- "Bags are full, need 2", "need upgrades": a new bag only behind one of the first, at the end of the thought or before
-- one of the second, on a line that opens with the bag ("LFM ubrs, my bags are full, need 2") and has no link and none
-- of otherThings, nor "LF2M" or "LF 2M".
local askWords, politeWords = set("need want wtb lf"), set("pls plz please")

-- Whether tokens[low..high] read as one thought: spaces, a hyphen, a "+" or a ":" between them.
local function isJoined(low, high)
  for k = low + 1, high do
    if BreakBefore(k, true) and not JoinedBefore(k) then
      return false
    end
  end
  return true
end
OwnBag.IsJoined = isJoined

-- "Bags full of mats", "full bags of mats", "bags of gold".
local function isFilled(k)
  if tokens[k + 1] == "full" then
    return tokens[k + 2] == "of" and isJoined(k, k + 2)
  elseif tokens[k + 1] ~= "of" then
    return false
  elseif tokens[k - 1] == "full" then
    return isJoined(k - 1, k + 1)
  end
  return payFill[tokens[k + 2]] and isJoined(k, k + 2) or false
end

-- "My bags are full", "bags are full". Not "my bags full mats": all the mats for them.
local function isFull(k, at)
  local after = tokens[k + 1]
  if beWords[after] and tokens[k + 2] == "full" then
    return isJoined(k, k + 2)
  elseif tokens[at] ~= "my" or not bagStates[after] or (after == "full" and tokens[k + 2] == "mats") then
    return false
  end
  return not BreakBefore(k + 1) and isJoined(at, k)
end

-- Whether the bag at tokens[k], with at the last word before it, "my" and its material, is a place: "in my linen
-- bag", "mats in bags", "mats in bank and bags", "mats in bank/bags". → "own"; "swap" for "bags and bank" without
-- "in", as "need bag and bank slots" wants one; or nil.
local function placeKind(k, at)
  if tokens[at] == "my" and bagHolders[tokens[at - 1]] and not BreakBefore(at) and isJoined(at, k) then
    return "own"
  end
  at = (articles[tokens[at]] or tokens[at] == "my") and at - 1 or at
  if tokens[at] == "in" and keptThere[tokens[at - 1]] then
    return isJoined(at - 1, k) and "own" or nil
  elseif tokens[at] == "bank" and tokens[at - 1] == "in" then
    return Tokenizer.SignBefore(k) == "/" and "own" or nil
  elseif tokens[at] == "and" and tokens[at - 1] == "bank" and isJoined(at - 1, k) then
    return tokens[at - 2] == "in" and "own" or "swap"
  end
  return tokens[k + 1] == "and" and tokens[k + 2] == "bank" and isJoined(k, k + 2) and "swap" or nil
end

-- "My bags have the mats", "WTB belt, bags have all mats". "LF someone to craft my bag have mats" reads the same, so
-- it is a wish when the line asks for nothing else.
local function holdsMats(k, at)
  if not holdWords[tokens[k + 1]] or BreakBefore(k + 1) then
    return false
  elseif tokens[at] == "my" then
    return isJoined(at, k)
  end
  return BreakBefore(k) and (tokens[k + 2] == "all" or tokens[k + 2] == "the")
end

-- "I have bag mats", "bag-mats", "bag (mats)". Not "i have bags, mats ready" or "i have bags + mats": across a sign only
-- a single "bag" goes with the mats.
local function isForBag(k)
  if not bagNeeds[tokens[k + 1]] then
    return false
  elseif not BreakBefore(k + 1) then
    return true
  end
  return (tokens[k] == "bag" or tokens[k] == "BAG") and (isJoined(k, k + 1) or Tokenizer.BracketBefore(k + 1))
end

-- → "own" for a bag that is no wish, "full" for one that may be the reason to want a new one (OwnBag.WantsNew), "swap"
-- for one that is the wish when the line asks for nothing else ("anyone trading bags?", "need bag and bank slots"),
-- "mats" for one that is it even beside a bare "LF crafter" ("i have bag mats"), or nil.
function OwnBag.Kind(k)
  local at = bagMaterials[tokens[k - 1]] and k - 2 or k - 1
  if isFilled(k) then
    return "own"
  elseif isFull(k, at) then
    return "full"
  elseif holdsMats(k, at) then
    return "swap"
  end
  local place = placeKind(k, at)
  if place then
    return place
  end
  at = (articles[tokens[at]] or tokens[at] == "my") and at - 1 or at
  if haveWords[tokens[at]] and (at == 1 or BreakBefore(at) or writers[tokens[at - 1]]) and isJoined(at, k) then
    return isForBag(k) and "mats" or "swap"
  end
  at = tokens[at] == "with" and at - 1 or at
  local isPay = payWords[tokens[at]]
  if not (isPay or swapWords[tokens[at]]) or not isJoined(at, k) or (crafterWords[tokens[k + 1]] and not BreakBefore(k + 1)) then
    return nil
  end
  return isPay and "own" or "swap"
end

-- Whether a word of the line stands for a new bag: "my bags are full, can someone make bigger ones".
function OwnBag.WantsNew(count)
  local opensWithBag = tokens[1] == "BAG" or tokens[1] == "BAGS" or tokens[2] == "BAG" or tokens[2] == "BAGS" -- as Matcher hides them
  local isAsked, isOther = false, Tokenizer.itemCount + Tokenizer.linkNameCount + Tokenizer.skippedLinks > 0
  for k = 1, count do
    local token = tokens[k]
    if newBag[token] and (not otherThings[tokens[k + 1]] or BreakBefore(k + 1)) then
      return true
    elseif slotWords[token] and k > 1 and byte(tokens[k - 1]) <= 57 and tokens[k + 1] ~= "left" then -- a number
      return true
    elseif byte(token) <= 57 and find(token, "^%d+slot") and tokens[k + 1] ~= "left" then
      return true
    elseif opensWithBag and askWords[tokens[k - 1]] and (token == "upgrades" or find(token, "^%d$")) and not BreakBefore(k) then
      isAsked = isAsked or k == count or politeWords[tokens[k + 1]] or (BreakBefore(k + 1) and not Tokenizer.BracketBefore(k + 1))
    end
    isOther = isOther or otherThings[token] ~= nil or find(token, "^lf%d+m?$") ~= nil or (tokens[k - 1] == "lf" and find(token, "^%d+m$") ~= nil)
  end
  return isAsked and not isOther
end

ns.OwnBag = OwnBag
return OwnBag
