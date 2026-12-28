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

local find = string.find
local tokens, BreakBefore, QuestionAfter = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.QuestionAfter

local anybody = { someone = true, somebody = true, anybody = true }
local beforeAnybody = { can = true, could = true, would = true, will = true, any = true, does = true }
local greetings = { hey = true, hi = true, hello = true, yo = true, pls = true, plz = true, please = true }
local askedYou = { can = true, could = true, would = true }
local offered = { want = true, wants = true, use = true, like = true }
local you = { you = true, u = true }
local crafts = { make = true, craft = true, ["do"] = true, enchant = true }
-- "Can you please make ...": one of these may stand before the verb.
local polite = { pls = true, plz = true, please = true, guys = true, also = true, still = true }
local bids = { offer = true, offers = true }
local searches = { lfg = true, searching = true, seeking = true }

-- Whether no punctuation stands before any of tokens[first..last].
local function isUnbroken(first, last)
  for k = first, last do
    if BreakBefore(k) then
      return false
    end
  end
  return true
end

-- Whether tokens[i] asks for work: "make", "please make".
local function asksToCraft(i)
  local verb = polite[tokens[i]] and i + 1 or i
  return crafts[tokens[verb]] == true and isUnbroken(i, verb)
end

-- "An offer" at tokens[k], behind "make me": the end of a sale. "Make me, offer 5g" is a customer's.
local function isBid(k)
  local at = (tokens[k] == "a" or tokens[k] == "an") and k + 1 or k
  return bids[tokens[at]] == true and isUnbroken(k, at)
end

-- Whether a crafter offers something from tokens[k] on, behind "someone want", "can someone use": "enchants?", "to
-- buy bags?". "To make me a robe", "my mats" and "5g for a robe" are a customer's words, and so is a later "make
-- me" or, in the same thought, "to make" ("use this cloth to make a robe"). "Want me to make" is an offer, and so
-- is "make me an offer".
local function isOffer(k, count)
  local word = tokens[k]
  if word == "my" or (word == "to" and tokens[k + 1] ~= "buy") or (word and find(word, "^%d+g$") and not BreakBefore(k)) then
    return false
  end
  for at = k, count do
    if crafts[tokens[at]] then
      local isForMe = tokens[at + 1] == "me" and not BreakBefore(at + 1) and not isBid(at + 2)
      if isForMe or (tokens[at - 1] == "to" and tokens[at - 2] ~= "me" and isUnbroken(k, at)) then
        return false
      end
    end
  end
  return true
end

-- "Someone make me a robe", "can somebody ...", "is there anybody ...". Not "i can enchant for someone" and "if
-- somebody wants fiery weapon", which crafters write, nor "someone want enchants?" (isOffer). Behind a greeting
-- only with a craft verb: "hey someone make me a robe", not "hi somebody told me ...".
local function asksAnybody(i, count)
  if not anybody[tokens[i]] or (offered[tokens[i + 1]] and isOffer(i + 2, count)) then
    return false
  end
  local before = tokens[i - 1]
  local isAsked = beforeAnybody[before] or (before == "there" and tokens[i - 2] == "is" and not BreakBefore(i - 1))
  return i == 1 or (isAsked and not BreakBefore(i)) or (i == 2 and greetings[before] == true and asksToCraft(3))
end

-- "Can you make ...", "could u please enchant ...".
local function asksYou(i)
  if not (askedYou[tokens[i]] and you[tokens[i + 1]]) then
    return false
  end
  return not BreakBefore(i + 1) and asksToCraft(i + 2)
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
  return isUnbroken(2, at) and index.professionWords[tokens[at]] ~= nil
end

-- → the word that makes the line a request, or nil, and whether only a buyer writes it so ("/w me" beside it is
-- no ad then). A first "someone" and "price?" stand in ads too, but no crafter writes "someone make ...".
function RequestWords.Find(index, count)
  if tokens[1] == "buying" or searchesCrafter(index) then
    return tokens[1], true
  end
  for i = 1, count do
    local token = tokens[i]
    if asksYou(i) or asksPrice(i) then
      return token, true
    elseif asksAnybody(i, count) then
      return token, i > 1 or asksToCraft(2)
    elseif token == "price" and QuestionAfter(i) then
      return token, false
    end
  end
  return nil, false
end

ns.RequestWords = RequestWords
return RequestWords
