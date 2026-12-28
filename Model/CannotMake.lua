local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Amounts = ns.CannotMakeAmounts or require("CraftAlert.Model.CannotMakeAmounts")
local Talk = ns.CannotMakeTalk or require("CraftAlert.Model.CannotMakeTalk")

-- Forever: whether a line that is about to alert asks only for recipes nobody here can make. Every
-- word must be explained: small talk, a request word, the lead's profession, one slot, a price, a
-- percentage of a want, part of a want, or the first word of an item that teaches one ("formula: ...").
-- One word that is not keeps the alert, and so does every doubt below.
-- Hot path: reads the Tokenizer buffers of the line and the lookup of CannotMakeLookup.Build. No
-- saved data, no Blizzard API, no table or closure per line; only name() joins strings.
local CannotMake = {}

local type, tonumber = type, tonumber
local byte, sub, lower, find = string.byte, string.sub, string.lower, string.find
local tokens, BreakBefore, PercentAfter = Tokenizer.tokens, Tokenizer.BreakBefore, Tokenizer.PercentAfter
local SignBefore = Tokenizer.SignBefore
local set, slotClass, canon, recipeItem = Words.Set, Words.slotClass, Words.canon, Words.recipeItem
local handPair, price, percent = Amounts.HandPair, Amounts.Price, Amounts.Percent
local filler, chatPhrase, possessionAt, asksNothing = Talk.filler, Talk.ChatPhrase, Talk.PossessionAt, Talk.AsksNothing
local mayGiveItem = Talk.MayGiveItem

local MAX_WORDS = 24 -- a longer line is no single clear want, and this bounds the cost
local MAX_WANTS = 3

local joins = set("and or")
local craftPlurals = set("enchants enchs enchantments leatherworks jewelcrafts")
-- After "and", "or", a sign or "any" these ask for a craft of their own, which may be one somebody here can make.
local craftWords = set("enchant enchantment enchants enchantments craft make do put service help")

-- The line in flight. A want is a string (the full name of a recipe that is no enchant), a number
-- (the ID of a linked recipe) or a table (the lookup's answers for an enchant's name or amount).
local wantList, wantCount = {}, 0
local mentions = 0 -- how often the line names a want, the same one again included
local class = nil -- the slot class the line names
local slotEnd = 0 -- the token after its last slot word
local namedAgain = false -- the same slot is named twice, the words apart
local anyHand = { weapon = true, blade = true } -- classes a one- or two-hander word makes exact
local mayBeTwoSlots = false -- "weapon" and a one- or two-hander word stand apart
local namesItem = false -- the line names an item that teaches a recipe ("Formula: ...")
local talkEnd = 0 -- tokens before it that joinsWants found to be small talk; what follows asks for no craft

-- → whether ask could be noted; nil (nothing unmakeable) and a fourth want cannot.
local function want(ask)
  if ask == nil then
    return false
  end
  mentions = mentions + 1
  for k = 1, wantCount do
    if wantList[k] == ask then
      return true
    end
  end
  if wantCount == MAX_WANTS then
    return false
  end
  wantCount = wantCount + 1
  wantList[wantCount] = ask
  return true
end

-- Notes the enchants of this amount. → used, or nil when there is no amount or nothing unmakeable gives it.
local function wantAmount(lookup, used, stat, n)
  local byAmount = used and lookup.amounts[stat]
  return byAmount and want(byAmount[n]) and used or nil
end

-- Notes the slot word of `used` tokens at tokens[i]. "1h" and "2h" make "weapon" or "sword" exact, in either
-- order, but only the one it touches: in "sword or weapon 1h" the sword may be another. → used, or
-- nil when it is a second slot.
local function slot(found, i, used)
  local apart = class ~= nil and (slotEnd ~= i or BreakBefore(i))
  if class == found then
    namedAgain = namedAgain or apart
  elseif anyHand[class] and anyHand[found] then -- "my weapon, a sword": it may be a two-hander
    namedAgain, found = namedAgain or apart, "blade"
  elseif class ~= nil then
    local wider = anyHand[found] and (class == "1h" or class == "2h")
    if not wider and not (anyHand[class] and (found == "1h" or found == "2h")) then
      return nil
    end
    mayBeTwoSlots = mayBeTwoSlots or apart or (namedAgain and not wider)
    found = wider and class or found
  end
  class, slotEnd = found, i + used
  return used
end

-- A token that starts with a digit: "1 hand", a price, a percentage, or an amount with its
-- stat. → tokens used, or nil.
local function number(lookup, i)
  local hand = handPair(i)
  if hand then
    return slot(hand, i, 2)
  end
  return price(i) or percent(i) or wantAmount(lookup, Amounts.NumberThenStat(i))
end

-- The longest unmakeable name that starts at tokens[i]. Its words touch, but for one hyphen.
-- "-threat" may ask for less of it (Cloak - Subtlety), so it is no name. → tokens used, or nil.
local function name(lookup, i)
  local phrases = lookup.phrases
  local phrase = canon[tokens[i]] or tokens[i]
  local space = find(phrase, " ", 1, true) -- "sp" reads as "spell power"
  local most = lookup.starts[space and sub(phrase, 1, space - 1) or phrase]
  if most == nil or Tokenizer.MinusBefore(i) then
    return nil
  end
  local found, used = phrases[phrase] and phrase, 1
  for k = 1, most - 1 do
    local token = tokens[i + k]
    if token == nil or BreakBefore(i + k, true) then
      break
    end
    phrase = phrase .. " " .. (canon[token] or token)
    if phrases[phrase] then
      found, used = phrase, k + 1
    end
  end
  if not found then
    return nil
  end
  local answers = phrases[found]
  return want(type(answers) == "table" and answers or found) and used or nil
end

-- "formula: enchant weapon - crusader", typed: the word right before a name or "enchant", which is
-- read next. Not in "crusader formula, enchant weapon", where it ends the thought before. A name in a
-- short spelling ("formula: lifesteal") keeps the alert.
local function startsRecipeItem(lookup, i)
  if not recipeItem[tokens[i]] or not Tokenizer.JoinedBefore(i + 1) then
    return false
  end
  local after = tokens[i + 1]
  local starts = after == "enchant" or lookup.starts[after] ~= nil
  namesItem = namesItem or starts
  return starts
end

-- Whether tokens[k] is a slot word or asks for a craft.
local function asksForCraft(k)
  local token = tokens[k]
  if token == nil then
    return false
  end
  token = lower(token) -- a slot word PhraseMatch.HideRefusedSlots hid
  return slotClass[token] ~= nil or craftWords[token] ~= nil or handPair(k) ~= nil
end

-- Whether the "and", "or" or sign before tokens[k] only joins what the line already asks for.
-- "lifestealing or 2h", "crusader and need 2h" and "70 armor or enchant cloak" ask for something
-- else, which may be makeable. A slot word counts even when a recipe name starts with it ("threat or
-- gloves enchant", with Gloves of Spell Mastery in the list).
local function joinsWants(index, k)
  if class ~= nil and wantCount == 0 then
    return false
  elseif k <= talkEnd then
    return true -- "crusader / pls / pls / ...": read once
  end
  local professionWords = index.professionWords
  local used = asksNothing(index, k)
  while used and not (craftWords[tokens[k]] or professionWords[tokens[k]]) do
    k = k + used
    used = asksNothing(index, k)
  end
  if asksForCraft(k) or professionWords[tokens[k]] then
    return false
  end
  talkEnd = k
  return true
end

-- Whether a "&", "+" or "/" before tokens[i] reads as "and". "w/" is "with", and in "+30 sp" and
-- "+1%" the "+" is the number's sign.
local function signJoins(i)
  local sign, touches = SignBefore(i)
  if sign == nil or (sign == "/" and tokens[i - 1] == "w") then
    return false
  end
  return not (sign == "+" and touches and (PercentAfter(i) or Amounts.NumberThenStat(i)))
end

-- A word that asks for nothing by itself. leadWord: see leadWordOf. A plural of the profession may
-- stand for more than the wants, so only the lead's own one ("any enchanters") counts.
local function isPlain(index, token, prof, leadWord)
  if filler[token] or index.intentSet[token] or token == leadWord then
    return true
  end
  return index.professionWords[token] == prof and sub(token, -1) ~= "s"
end

-- → how many tokens from tokens[i] on are explained, or nil: keep the alert.
local function explain(index, lookup, i, prof, leadWord)
  local token = tokens[i]
  if filler[token] and not lookup.starts[token] then
    return 1 -- most words of a line
  elseif joins[token] then
    return joinsWants(index, i + 1) and 1 or nil
  elseif token == "any" and asksForCraft(i + 1) then
    return nil -- "any weapon enchant", also after a comma: whatever the crafter has
  end
  local first = byte(token, 1)
  if first >= 48 and first <= 57 and not slotClass[lower(token)] then
    return number(lookup, i)
  end
  local used = chatPhrase(i) or wantAmount(lookup, Amounts.StatThenNumber(i)) or name(lookup, i) -- "robe of the void" is a name
  if used then
    return used
  end
  if first <= 90 then -- a slot word PhraseMatch.HideRefusedSlots hid: "WEAPON", "2H"
    token = lower(token)
  end
  local found = slotClass[token]
  if found then
    return slot(found, i, 1)
  end
  found = handPair(i)
  if found then
    return slot(found, i, 2)
  end
  local isTalk = isPlain(index, token, prof, leadWord) or startsRecipeItem(lookup, i)
  return possessionAt(i) or (isTalk and 1) or nil
end

-- The recipe an item link's text teaches ("formula enchant weapon crusader"). → its ID, or nil.
local function taughtRecipe(lookup, text)
  local space = find(text, " ", 1, true)
  return space and recipeItem[sub(text, 1, space - 1)] and lookup.ids[sub(text, space + 1)] or nil
end

-- The recipe that makes the item of link k when its text names none: the text is in the sender's language
-- ("[Antorcha de luz]"). Not an item the index has: somebody here makes it. → the recipe's ID, or nil.
local function madeBy(index, lookup, k)
  local itemID = Tokenizer.linkItems[k]
  if lookup.phrases[Tokenizer.linkNames[k]] or not itemID or index.itemIndex[itemID] then
    return nil
  end
  return lookup.items[itemID]
end

-- Whether every link of the line is a recipe of prof nobody can make: an enchant link by its ID, an
-- item link by its text or its item, one to the item that teaches a recipe by that recipe. A link without
-- text says nothing.
local function linksAreWants(index, lookup, prof)
  if Tokenizer.itemCount > Tokenizer.linkNameCount then
    return false
  end
  for k = 1, Tokenizer.linkNameCount do
    local text = Tokenizer.linkNames[k]
    local id = Tokenizer.linkIDs[k]
    if not id then
      id = taughtRecipe(lookup, text)
      namesItem = namesItem or id ~= nil
      id = id or madeBy(index, lookup, k)
    end
    local linkedProf = id and lookup.links[id] or (not id and lookup.phrases[text])
    if linkedProf ~= prof or not want(id or text) then
      return false
    end
  end
  return true
end

-- The word a profession lead without a recipe came from, also a typo ("enchater"), else nil. The
-- plural of the craft ("enchants", "enchnts") asks for several of them, so it is nil too; that of the
-- crafter ("enchanters", "enchaters") is small talk.
local function leadWordOf(index, result)
  local word = result.kind == "profession" and result.entryCount == 0 and result.why[2] or nil
  if word == nil or craftPlurals[word] then
    return nil
  end
  local isTypo = index.professionWords[word] == nil
  return not (isTypo and find(word, "[^r]s$")) and word or nil
end

-- Whether nobody can make any of the wants. A slot beside a link or a full recipe name may be a
-- second want, so it keeps the alert. With several wants, or one named twice ("30 sp to my weapon and
-- 30 sp to my dagger"), the slot may belong to only one of them, so each must be out of reach without it too.
-- In "crusader +10 stam on chest" it does: no Crusader goes on a chest, so the slot says nothing about it.
-- An amount has no slot of its own ("for dagger, 30 sp or 7 agi"), and a name that only says a stat may mean
-- another enchant ("superior def to bracer" is Deflection), so there the slot stays a doubt.
local function allOutOfReach(lookup, prof)
  if mentions > 1 and mayBeTwoSlots then
    return false
  end
  local isSlotTaken = false -- whether the slot fits one of the wants
  for k = 1, wantCount do
    local ask = wantList[k]
    if type(ask) == "table" then
      local cannot = ask[class or "any"]
      isSlotTaken = isSlotTaken or cannot == true
      local withoutSlot = mentions == 1 or ask.any == true
      local isOut = cannot == true or (cannot == nil and mentions > 1 and ask.from == "name")
      if ask.prof ~= prof or not isOut or not withoutSlot then
        return false
      end
    elseif class ~= nil or (type(ask) == "string" and lookup.phrases[ask] ~= prof) then
      return false
    else
      isSlotTaken = true -- a full name or a link, and the line names no slot
    end
  end
  return isSlotTaken
end

-- Whether a want by name has exactly n percent in its own text, for the slot the line names.
local function isPercentOfWant(n)
  for k = 1, wantCount do
    local ask = wantList[k]
    local classes = type(ask) == "table" and ask.percents and ask.percents[n]
    if classes and classes[class or "any"] then
      return true
    end
  end
  return false
end

-- "1% shield crit": every percentage of the line must be that of a want by name. One that is not may
-- ask for something else, and so may any percentage beside a link. The order does not matter, so
-- this reads the finished line.
local function percentsMatch()
  for i = 1, Tokenizer.tokenCount do
    if PercentAfter(i) and (Tokenizer.linkNameCount > 0 or not isPercentOfWant(tonumber(tokens[i]))) then
      return false
    end
  end
  return true
end

-- A customer can own the item that teaches a recipe, and whoever learns it can serve them. So beside
-- one, a word that may say so keeps the alert, and so does any "and", "or", sign or "any formula":
-- it may join the item to the mats, or a second want to the first. In "crusader, have mats, [Formula:
-- ...]" the craft is named already, so the item may be one more thing the customer brings.
local function mayHoldItem()
  if mentions > 1 then
    return true
  end
  for i = 1, Tokenizer.tokenCount do
    local token = tokens[i]
    local isAnyItem = token == "any" and recipeItem[tokens[i + 1]]
    if isAnyItem or joins[token] or signJoins(i) or mayGiveItem(i) then
      return true
    end
  end
  return Tokenizer.SignAfterLast()
end

-- index: the live index, whose .cannot holds CannotMakeLookup.Build's tables. result: the finished
-- match of the line in the Tokenizer buffers. → whether nobody here can make what the line asks for.
function CannotMake.Judge(index, result)
  local lookup = index.cannot
  local count = Tokenizer.tokenCount
  if lookup == nil or count > MAX_WORDS or Tokenizer.skippedLinks > 0 then
    return false
  end
  wantCount, mentions, talkEnd = 0, 0, 0
  class, namedAgain, mayBeTwoSlots, namesItem = nil, false, false, false
  local prof, leadWord = result.prof, leadWordOf(index, result)
  if not linksAreWants(index, lookup, prof) then
    return false
  end
  local i = 1
  while i <= count do
    if (class or wantCount > 0) and signJoins(i) and not joinsWants(index, i) then
      return false
    end
    local used = explain(index, lookup, i, prof, leadWord)
    if not used then
      return false
    end
    i = i + used
  end
  if not allOutOfReach(lookup, prof) or Tokenizer.MeansOrMore(Amounts.EndsPrice) then
    return false
  end
  return percentsMatch() and not (namesItem and mayHoldItem())
end

ns.CannotMake = CannotMake
return CannotMake
