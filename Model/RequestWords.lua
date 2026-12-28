local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")

-- Requests without a word of the settings list (user ruling 2026-12-28): "can someone make me a robe", "how
-- much for fiery weapon", "buying bags", "LFG enchanter". Built in, not in that list, since most of these words
-- count only in their place in the line: crafters write "someone" and "price" in their ads too. Asked only for
-- a line no intent word asks for anything in; Tokenizer.requestHints lets such a line through the prefilter.
local RequestWords = {}

local tokens, BreakBefore, QuestionAfter = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.QuestionAfter

local anybody = { someone = true, somebody = true, anybody = true }
local beforeAnybody = { can = true, could = true, would = true, will = true, any = true }
local askedYou = { can = true, could = true, would = true }
local offered = { want = true, wants = true, use = true, like = true }
local you = { you = true, u = true }
local crafts = { make = true, craft = true, ["do"] = true, enchant = true }
local searches = { lfg = true, searching = true, seeking = true }

-- "Someone make me a robe", "can somebody ...", "is there anybody ...". Not "i can enchant for someone" and "if
-- somebody wants fiery weapon", which crafters write, nor "someone want enchants?"; "someone want to make me a
-- robe" and "can someone use my mats" are a customer's again.
local function asksAnybody(i)
  if not anybody[tokens[i]] then
    return false
  elseif offered[tokens[i + 1]] and tokens[i + 2] ~= "to" and tokens[i + 2] ~= "my" then
    return false
  end
  local before = tokens[i - 1]
  local isAsked = beforeAnybody[before] or (before == "there" and tokens[i - 2] == "is" and not BreakBefore(i - 1))
  return i == 1 or (isAsked and not BreakBefore(i)) or false
end

-- "Can you make ...", "could u enchant ...".
local function asksYou(i)
  return askedYou[tokens[i]] and you[tokens[i + 1]] and crafts[tokens[i + 2]] and not (BreakBefore(i + 1) or BreakBefore(i + 2))
end

-- "How much is ...", "how much for ...".
local function asksPrice(i)
  local after = tokens[i + 2]
  return tokens[i] == "how" and tokens[i + 1] == "much" and (after == "is" or after == "for") and not (BreakBefore(i + 1) or BreakBefore(i + 2))
end

-- "LFG enchanter", "searching for a tailor": the first word, with a crafter right after it. Without one it is a
-- player looking for a group.
local function searchesCrafter(index)
  if not searches[tokens[1]] then
    return false
  end
  local at = tokens[2] == "for" and 3 or 2
  if tokens[at] == "a" or tokens[at] == "an" then
    at = at + 1
  end
  for k = 2, at do
    if BreakBefore(k) then
      return false
    end
  end
  return index.professionWords[tokens[at]] ~= nil
end

-- → the word that makes the line a request, or nil, and whether only a buyer writes it so ("/w me" beside it is
-- no ad then). A first "someone" and "price?" stand in ads too.
function RequestWords.Find(index, count)
  if tokens[1] == "buying" or searchesCrafter(index) then
    return tokens[1], true
  end
  for i = 1, count do
    local token = tokens[i]
    if asksYou(i) or asksPrice(i) then
      return token, true
    elseif asksAnybody(i) then
      return token, i > 1
    elseif token == "price" and QuestionAfter(i) then
      return token, false
    end
  end
  return nil, false
end

ns.RequestWords = RequestWords
return RequestWords
