local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local PlayerName = ns.PlayerName or require("CraftAlert.Core.PlayerName")
local Constants = ns.Constants or require("CraftAlert.Core.Constants")
local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local ClassArmor = ns.ClassArmor or require("CraftAlert.Model.ClassArmor")
local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local PhraseMatch = ns.PhraseMatch or require("CraftAlert.Model.PhraseMatch")
local StatSlot = ns.StatSlot or require("CraftAlert.Model.StatSlot")
local TypoPass = ns.TypoPass or require("CraftAlert.Model.TypoPass")
local Candidates = ns.MatchCandidates or require("CraftAlert.Model.MatchCandidates")
local WordGroups = ns.WordGroups or require("CraftAlert.Model.WordGroups")
local CannotMakeWords = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Amounts = ns.CannotMakeAmounts or require("CraftAlert.Model.CannotMakeAmounts")
local CannotMake = ns.CannotMake or require("CraftAlert.Model.CannotMake")
local Talk = ns.CannotMakeTalk or require("CraftAlert.Model.CannotMakeTalk")
local EnchantAsk = ns.EnchantAsk or require("CraftAlert.Model.EnchantAsk")
local OwnBag = ns.OwnBag or require("CraftAlert.Model.OwnBag")
local ItemNames = ns.ItemNames or require("CraftAlert.Model.ItemNames")
local RequestWords = ns.RequestWords or require("CraftAlert.Model.RequestWords")
local FieryName = ns.FieryName or require("CraftAlert.Model.FieryName")

-- Hot path, spec §6.3 steps 1-4: gate, prefilter + tokenize, intent, match. Reads only the
-- index (never CraftAlertDB or settings), calls no Blizzard API but issecretvalue (except one
-- GetPlayerInfoByGUID per line: in step 4.4 when the class-armor rule applies, see
-- docs/specs/2026-10-20-class-armor-design.md §4 rule 8, or in step 4.7 on a bare "LF crafter"
-- line, which step 4.4 never asks about), and creates no table or closure per
-- line: buffers are module-level and reused. A match fills the one module-level `result`;
-- callers copy what they keep.
local Matcher = {}

local find = string.find
local byte, strLower = string.byte, string.lower
local type, tonumber, pairs, ipairs = type, tonumber, pairs, ipairs
local issecretvalue = FlavorCompat.issecretvalue
local Normalize = PlayerName.Normalize
local Scan, Tokenize = Tokenizer.Scan, Tokenizer.Tokenize
local tokens, itemIDs = Tokenizer.tokens, Tokenizer.itemIDs
local BreakBefore, JoinedBefore = Tokenizer.BreakBefore, Tokenizer.JoinedBefore
local NumberThenStat, canon, rankWords = Amounts.NumberThenStat, CannotMakeWords.canon, Constants.rankWords

local result = Candidates.result
---@type table
local index = nil
local tokenCount = 0
local intentToken = nil
local hasHours = false -- whether the line holds "1h" or "2h" (intentStop sets it, for hideTimes)
local hasNonGear = false -- whether the line holds "sleeping bag" or "silk cloth" (intentStop sets it)
local hasBag = false -- whether the line holds "bag" or "bags" (intentStop sets it, for hideOwnBags)
local hasOwnBag = false -- whether hideOwnBags took one out of the token buffer
local hasItemName = false -- whether the line holds a word of ItemNames (intentStop sets it)
local hasFiery = false -- whether the line holds "fiery" (intentStop sets it)
local hasEnchanted = false -- whether the line holds "enchanted" (intentStop sets it)
local hasEnchantment = false -- whether the line holds "enchantment" (intentStop sets it)
local lineGuid = nil -- the sender GUID of the line in flight; nil for MatchUngated (the Settings Test page)

Matcher.lastStop = "nomatch"

local ENCHANTER = { {} } -- stands for an enchant nobody here knows (PhraseMatch.IsForeign)

-- Stores the index and hands its intent list to the Tokenizer (an Index.OnRebuilt callback).
function Matcher.SetIndex(newIndex)
  index = newIndex
  ENCHANTER[1].prof = newIndex.enchantingKey
  Tokenizer.Configure(newIndex.intentList)
  Candidates.Reset(newIndex.professionOrder)
  PhraseMatch.Reset()
  WordGroups.Reset()
  TypoPass.Reset()
end

local function stop(reason)
  Matcher.lastStop = reason
  return nil
end

local WHISPER_ME = "/w me"
local WHISPER_ME_END = #WHISPER_ME
-- Words only a buyer writes, so "/w me" beside one is no ad.
local buyerWords = Constants.buyerWords
-- "1h" and "2h" -> what a time ("back in 2h") becomes in the token buffer: as long, so token
-- positions hold, and not lowercase, so no step knows it.
local timeTokens = { ["1h"] = "1H", ["2h"] = "2H" }
-- "bag" after "sleeping" and "cloth" after its material -> what they become, in the same way (hideNonGear).
local nonGearTokens = { bag = "BAG", bags = "BAGS", cloth = "CLOTH" }
local clothMaterials = CannotMakeWords.Set("linen wool woolen silk mageweave rune fel moon netherweave frostweave")
-- The tokens intentStop reads an ad shape from, or that may be a time, no gear, "fiery", "enchanted", "enchantment",
-- the name of an item or a misspelled word.
local noticedWords = CannotMakeWords.Set("crafting pst craft work 1h 2h bag bags cloth fiery enchanted enchantment enchantments")
local enchantmentWords = { enchantment = true, enchantments = true }
local misspelled = Slang.misspelled
for _, words in ipairs({ ItemNames.words, misspelled }) do
  for word in pairs(words) do
    noticedWords[word] = true
  end
end
local MAX_CORRECTIONS = 4 -- per line: each builds a string

-- A byte of Tokenizer.WORD (letters, digits, apostrophe, bytes 128-255) in lowercase text.
local function isWordByte(b)
  return (b >= 97 and b <= 122) or (b >= 48 and b <= 57) or b == 39 or b >= 128
end

-- "/w me" as a whole word ("/w me", "/w me." but not "/w meow").
local function whisperMe(lower)
  local at = find(lower, WHISPER_ME, 1, true)
  while at do
    local after = byte(lower, at + WHISPER_ME_END)
    if after == nil or not isWordByte(after) then
      return true
    end
    at = find(lower, WHISPER_ME, at + 1, true)
  end
  return false
end

-- Whether the line reads like a customer who offers a crafter skill points: a question, or mats that
-- are not "your mats". A crafter's ad names materials too ("don't wanna waste materials"), so that word
-- needs a "have". nil until the first ask, so a line of many "need to skill up" is searched once.
local isOffer = nil

local function offersSkillUp(lower)
  if isOffer == nil then
    local namesMats = find(lower, "mats", 1, true) or (find(lower, "materials", 1, true) and find(lower, "have", 1, true))
    local hasOwnMats = namesMats ~= nil and not find(lower, "your", 1, true)
    isOffer = hasOwnMats or find(lower, "?", 1, true) ~= nil
  end

  return isOffer
end

-- The words between a crafter and their own "need". After any other word it may be the reader's: "if
-- you need to skill up", "enchanters that need to skill up".
local ownNeed = { i = true, just = true, still = true, really = true }

-- "Need to skill up!!!": whether the "need" at tokens[i] is a crafter's, who offers work for skill
-- points. Not across punctuation ("i need to, skill up ..."); a hyphen joins "skill-up".
local function needsSkillUp(i, lower)
  if tokens[i] ~= "need" or tokens[i + 1] ~= "to" then
    return false
  end
  local isTwoWords = tokens[i + 2] == "skill" and tokens[i + 3] == "up" and not BreakBefore(i + 3, true)
  if not isTwoWords and tokens[i + 2] ~= "skillup" then
    return false
  elseif BreakBefore(i + 1) or BreakBefore(i + 2) then
    return false
  end
  local isOwn = i == 1 or ownNeed[tokens[i - 1]] or BreakBefore(i)
  return isOwn and not offersSkillUp(lower)
end

-- "Anything you need": whether the "need" at tokens[i] is the reader's, in a crafter's offer. Not across
-- punctuation. "What you need" and "if you need" are a customer's words too, and so is "whatever you need"
-- with what a customer does about it: "i have ...", "i'll get you ...", "... i have".
local offeredAll = { anything = true, whatever = true }
local bringsWords = CannotMakeWords.Set([[have got bring bringing give giving pay paying tip tipping provide supply send sending get getting
  buy farm mail]])

-- Whether a customer has or brings the "anything" at tokens[at] (then "you need", which ends at tokens[last]).
local function isBrought(at, last)
  local owns = tokens[last + 2] == "have" or tokens[last + 2] == "got"
  if owns and tokens[last + 1] == "i" and not (BreakBefore(last + 1) or BreakBefore(last + 2)) then
    return true
  end
  local receiver = tokens[at - 1]
  local verbAt = (receiver == "you" or receiver == "u") and at - 2 or at - 1
  return bringsWords[tokens[verbAt]] == true and not BreakBefore(at) and (verbAt == at - 1 or not BreakBefore(at - 1))
end

local function offersAnything(i)
  local reader = tokens[i - 1]
  if tokens[i] ~= "need" or not (reader == "you" or reader == "u") or not offeredAll[tokens[i - 2]] then
    return false
  end
  return not (BreakBefore(i - 1) or BreakBefore(i) or isBrought(i - 2, i))
end

-- "Need 3 tanks 3 healers", "looking for healers": whether the intent word at tokens[i] asks for
-- players of a raid, whose loot rules may name a bag. One role without a number says too little: "LF
-- tank enchants". A high number is an amount: "55 heals on weapon". Not across punctuation.
local MAX_PLAYERS = 10
local roles = { tank = true, tanks = true, healer = true, healers = true, heals = true, dps = true, rdps = true, mdps = true }
local pluralRoles = { tanks = true, healers = true }

local function asksForPlayers(i)
  local at = tokens[i + 1] == "for" and i + 2 or i + 1
  local number = tonumber(tokens[at])
  local hasNumber = number ~= nil and number <= MAX_PLAYERS
  local last = hasNumber and at + 1 or at
  if not (hasNumber and roles or pluralRoles)[tokens[last]] then
    return false
  end
  for k = i + 1, last do
    if BreakBefore(k) then
      return false
    end
  end

  return true
end

-- Whether the line names a profession or a craft. Then a request for players is one for a crafter as
-- well: "LF 2 dps and an enchanter for mongoose".
local function namesCraft()
  for i = 1, tokenCount do
    local token = tokens[i]
    if index.professionWords[token] or WordGroups.cueWords[token] then
      return true
    end
  end

  return false
end

-- Who a "looking for work" is about. A word that asks for somebody makes it a customer's question ("any
-- enchanter in org looking for work", "if u r looking for work"), a word of the writer's own makes it an
-- ad, and so does "need" ("anyone need enchants enchanter looking for work"), but for the "need" of
-- needsCrafter.
local seekers = {
  any = "other",
  any1 = "other",
  anyone = "other",
  anybody = "other",
  who = "other",
  ["who's"] = "other",
  whos = "other",
  u = "other",
  ur = "other",
  you = "other",
  ["you're"] = "other",
  someone = "other",
  somebody = "other",
  whoever = "other",
  which = "other",
  ["if"] = "other",
  lf = "other",
  lf1m = "other",
  wtb = "other",
  looking = "other",
  i = "writer",
  im = "writer",
  ["i'm"] = "writer",
  need = "writer",
}
local articles = { a = true, an = true }
local fewWords = { ["1"] = true, some = true }
local crafterNames = CannotMakeWords.Set(
  "enchanter enchanters tailor tailors blacksmith blacksmiths smith smiths bs leatherworker leatherworkers lw lwer lwers "
    .. "jewelcrafter jewelcrafters jc jcer alchemist alchemists engineer engineers scribe scribes crafter crafters"
)
-- "Enchanters looking for work" asks who is: an ad speaks of one crafter.
local manyCrafters = CannotMakeWords.Set([[enchanters tailors blacksmiths smiths leatherworkers lwers jewelcrafters alchemists engineers
  scribes crafters]])
local skillWords = CannotMakeWords.Set("lvl level max maxed good skilled experienced trusted high decent 300 375 450")
local MAX_SKILL_WORDS = 2 -- "need lvl 300 enchanter"
local SEEKER_REACH = 8 -- the words read back from "looking": this bounds the cost

-- "need an enchanter", "need enchanter", "need 1 enchanter", "need lvl 300 enchanter": whether the "need" at
-- tokens[k] asks for a crafter.
local function needsCrafter(k)
  local after = tokens[k + 1]
  if articles[after] or (fewWords[after] and crafterNames[tokens[k + 2]]) then
    return true
  end
  local at = k + 1
  while skillWords[tokens[at]] and at <= k + MAX_SKILL_WORDS do
    at = at + 1
  end
  return crafterNames[tokens[at]] == true
end

-- Whether tokens k - 1 and k read as one thought: also "enchanter/tailor", "enchanter & tailor" and "enchanter
-- (300) looking".
local function goesOn(k)
  if not BreakBefore(k) or Tokenizer.BracketedNumber(k) or Tokenizer.BracketedNumber(k - 1) then
    return true
  end
  if crafterNames[tokens[k - 1]] == nil or crafterNames[tokens[k]] == nil then
    return false
  end
  local sign = Tokenizer.SignBefore(k)
  return sign == "/" or sign == "&"
end

-- Whether the "looking for work" whose first word is tokens[looking] is said of somebody else. The nearest
-- word of seekers decides, within one thought.
local function isAskedOfOthers(looking)
  if manyCrafters[tokens[looking - 1]] and not BreakBefore(looking) then
    return true
  end
  for k = looking - 1, looking - SEEKER_REACH, -1 do
    if k < 1 or not goesOn(k + 1) then
      return false
    end
    local token = tokens[k]
    local seeker = seekers[token]
    if seeker then
      return seeker == "other" or (token == "need" and needsCrafter(k))
    elseif token == "there" and (tokens[k - 1] == "is" or tokens[k - 1] == "are") then
      return true -- "is there an enchanter ...", not "hi there"
    end
  end
  return false
end

-- "Looking for work on my cloak", "... done", "... to be done", "... for my bracers": whether the words after
-- the "work" at tokens[i] make it a customer's. "Looking for work, on now" is another thought.
local customersWork = { on = true, done = true, needed = true }

local function isCustomersWork(i)
  local after, second = tokens[i + 1], tokens[i + 2]
  local isTheirs = customersWork[after] or (after == "to" and second == "be") or (after == "for" and second == "my")
  return isTheirs and not BreakBefore(i + 1)
end

-- "Enchanter looking for work": whether the "work" at tokens[i] ends the long form of "lfw". Not across
-- punctuation, nor in "looking for enchanter, work on 5 items", nor where a customer writes it: only they
-- ask "looking for work?".
local function isLookingForWork(i)
  local link = tokens[i - 1]
  if not (link == "for" or link == "4") or tokens[i - 2] ~= "looking" or BreakBefore(i - 1) or BreakBefore(i) then
    return false
  end
  return not (Tokenizer.QuestionAfter(i) or isCustomersWork(i) or isAskedOfOthers(i - 2))
end

-- Whether the "bag" or "cloth" at tokens[i] is no gear by the word before it: "sleeping bag", "silk cloth".
local function isNonGear(i)
  local before = tokens[i - 1]
  if tokens[i] == "cloth" then
    return clothMaterials[before] == true
  end
  return before == "sleeping"
end

-- Step 3: an intent token (else a request of RequestWords), then no blocker token and no ad shape. "/w me" is an ad shape
-- unless a buyer's word asks (user ruling 2026-10-24: "lfc [item] /w me" is a request).
local function intentStop(lower)
  local intentSet, blockerSet = index.intentSet, index.blockerSet
  local blocked, crafting, pst, ad, canCraft, buyer = false, false, false, false, false, false
  local intent, playersIntent = nil, nil
  hasHours, hasNonGear, hasItemName, hasFiery, hasEnchantment, isOffer = false, false, false, false, false, nil
  hasBag, hasOwnBag, hasEnchanted = false, false, false
  local corrections = 0
  for i = 1, tokenCount do
    local token = tokens[i]
    if intent == nil and intentSet[token] and not needsSkillUp(i, lower) and not offersAnything(i) then
      if asksForPlayers(i) then
        playersIntent = playersIntent or token
      else
        intent = token
      end
    end
    buyer = buyer or buyerWords[token] == true
    if blockerSet[token] then
      blocked = true
    elseif noticedWords[token] then -- one lookup for most tokens, not four compares
      if timeTokens[token] then
        hasHours = true
      elseif nonGearTokens[token] then
        hasNonGear = hasNonGear or isNonGear(i)
        hasBag = hasBag or token ~= "cloth"
      elseif misspelled[token] then
        if corrections < MAX_CORRECTIONS then
          corrections = corrections + 1
          Tokenizer.Correct(i, misspelled[token])
        end
      elseif token == "fiery" then
        hasFiery = true
      elseif token == "enchanted" then
        hasEnchanted = true
      elseif enchantmentWords[token] then
        hasEnchantment = true
      elseif token == "crafting" then
        crafting = true
      elseif token == "pst" then
        pst = true
        ad = ad or crafting -- "crafting ... pst"
      elseif token == "craft" and tokens[i - 1] == "can" then
        canCraft = true
      elseif token == "work" and tokens[i + 1] ~= "order" and (tokens[i - 1] == "lf" or isLookingForWork(i)) then
        ad = true -- "Enchanter LF work /w me" (user ruling 2026-10-24); "LF work order" is a buyer
      elseif ItemNames.words[token] then
        hasItemName = true
      end
    end
  end
  if intent == nil and playersIntent and namesCraft() then
    intent = playersIntent
  end
  if intent == nil then
    local isBuyer
    intent, isBuyer = RequestWords.Find(index, tokenCount)
    buyer = buyer or isBuyer
  end
  buyer = buyer or (intent == "buying" and tokens[1] == "buying") -- also where the player's list holds "buying"
  intentToken = intent
  if intentToken == nil then
    return "intent"
  end
  if blocked or ad or (canCraft and pst) or (not buyer and whisperMe(lower)) then
    return "blocker"
  end
  return nil
end

-- "in 2h", "2h ago": a time, unless a weapon noun follows ("any point in 2h maces"). "for 2h" is
-- a time only where nothing says what the weapon is wanted for (wantsHand, namesWish).
local timeBefore = { ["in"] = true, after = true, within = true, about = true, last = true, next = true, ["for"] = true }
local timeAfter = { left = true, ago = true, later = true }
-- The nouns "1h" and "2h" describe. No other slot word: those after a time are everyday words
-- ("in 1h back to org", "in 2h head to").
local everydaySlot = Slang.everydaySlot
local weaponNouns = CannotMakeWords.Set("wep weps weap weaps wpn wpns spear spears")
for word in pairs(Slang.weaponNouns) do
  weaponNouns[word] = true
end

-- Whether the line holds a crafting cue word or "weapon" ("LF crafter with a recipe for 2h"): nil
-- until the first ask, so a line of many "for 2h" is scanned once (wantsHand reads it without a call).
local lineCue = nil

local function hasCue()
  if lineCue == nil then
    lineCue = false
    local cueWords = WordGroups.cueWords
    for i = 1, tokenCount do
      local token = tokens[i]
      if cueWords[token] or token == "weapon" or token == "weapons" then
        lineCue = true
        break
      end
    end
  end
  return lineCue
end

local MAX_AMOUNT_ASKS = 4 -- per line: more "for 2h" than that are no request, and this bounds the cost
local amountAsks, nameAsks = 0, 0

-- Whether the "for" at tokens[i] is about a weapon: "looking for 2h", a stat or a recipe's word
-- before it ("agility for 2h", "fiery for 2h"), an amount on Forever ("65 sp for 2h"), or a line with a cue.
local function wantsHand(i)
  local before = tokens[i - 1]
  local isNamed = before and (before == "looking" or StatSlot.statWords[before] or index.phraseIds[before])
  if isNamed or lineCue or (lineCue == nil and hasCue()) then
    return true
  end
  amountAsks = amountAsks + 1
  return index.readsAmounts and amountAsks <= MAX_AMOUNT_ASKS and EnchantAsk.EndsAt(i - 1)
end

-- The words that say what a weapon is wanted for: a stat, spell power, an enchant or "blade" (no weaponNoun: "in 1h
-- blades edge"); "rank" for a rank, which says it only before one of them.
local wishWords = { spell = "wish", enchant = "wish", blade = "wish", blades = "wish" }
for word in pairs(rankWords) do
  wishWords[word] = "rank"
end
for word in pairs(StatSlot.statWords) do
  wishWords[word] = "wish"
end
for word, name in pairs(canon) do
  wishWords[word] = wishWords[word] or (name == "spell power" and "wish") or nil
end

-- Whether a recipe's name starts at tokens[k]. The names under one first word are many, so few asks per line.
local function startsName(k)
  if not index.phraseIds[tokens[k]] or nameAsks == MAX_AMOUNT_ASKS then
    return false
  end
  nameAsks = nameAsks + 1
  return PhraseMatch.StartsName(index, k)
end

-- Whether tokens[k] names what a weapon is wanted for: a stat, a recipe, or a rank with one of them behind it. "On for
-- 2h of course" and "for 2h major lag" name nothing, though "of" and "major" are words of recipes.
local function isWish(k)
  local kind = wishWords[tokens[k]]
  if kind == "wish" or startsName(k) then
    return true
  end
  return kind == "rank" and not BreakBefore(k + 1) and (wishWords[tokens[k + 1]] == "wish" or startsName(k + 1))
end

-- "LF someone for 2h copper": right behind one of these any word of a recipe's name says what is wanted, but for the
-- words most lines hold ("need someone for 2h of farming").
local askedOnes = CannotMakeWords.Set("someone somebody anyone anybody")
local commonWords = CannotMakeWords.Set("of the to a an and in on at or with big")
local readyGear = CannotMakeWords.Set("gear pot pots potion potions flask flasks elixir elixirs buff buffs food")

-- "Need someone for 2h agility", "for 2h 25 agi", "for 2h with agility", "for 2h (agility)": whether the words behind
-- the "1h" or "2h" at tokens[i] say what the weapon is wanted for; who: the word before "for". Not across punctuation
-- but a hyphen, a "+", a ":" and an opening bracket, no everyday word ("for 2h, back in 5", "for 2h back in 5") and not
-- "with agility gear" or what a tank should bring ("LF tank for 1h with 490 defense"). The lookups come first, as most
-- words behind a time are neither a wish nor a number.
local function namesWish(i, who)
  local k = i + 1
  local isWith = tokens[k] == "with" and not BreakBefore(k)
  if isWith then
    k = tokens[k + 1] == "some" and k + 2 or k + 1
  end
  local after = tokens[k]
  local isWord = wishWords[after] or index.phraseIds[after]
  if not isWord and (after == nil or byte(after) > 57) then -- no number
    return false
  elseif BreakBefore(k, true) and not JoinedBefore(k) and not Tokenizer.BracketBefore(k) then
    return false
  elseif roles[who] and (isWith or (BreakBefore(k) and not JoinedBefore(k))) then
    return false
  elseif not isWord then
    return NumberThenStat(k) ~= nil
  elseif isWith and readyGear[tokens[k + 1]] then
    return false
  elseif (after == "blade" or after == "blades") and tokens[k + 1] == "edge" and not BreakBefore(k + 1, true) then
    return false -- the place
  end
  return (askedOnes[who] and not commonWords[after] and not everydaySlot[after]) or isWish(k)
end

-- "Im on for 1h", "LF plate belt, here for 1h": whether the word of presence at tokens[k] says how long the customer is
-- there. Not "anyone on for 2h agility?".
local presence, selfWords = CannotMakeWords.Set("on online here"), CannotMakeWords.Set("im m am ill be")

local function saysPresent(k)
  return k > 1 and (selfWords[tokens[k - 1]] or BreakBefore(k)) or false
end

-- The first token of the time phrase that ends at tokens[i]: over "1-" or "1h-" ("in 1-2h"; the
-- "1h" is hidden by then) and over "like" or "over" ("for like 2h"), else i. Only a hyphen makes a
-- range: "1 2h" is one weapon.
local timeLinks = { ["1"] = "range", ["1H"] = "range", like = "filler", over = "filler" }

local function timeStart(i)
  if timeLinks[tokens[i - 1]] == "range" and BreakBefore(i) and not BreakBefore(i, true) then
    i = i - 1
  end
  if timeLinks[tokens[i - 1]] == "filler" and not BreakBefore(i) then
    i = i - 1
  end
  return i
end

-- Whether the "left" at tokens[i] is the hand ("1h left hand", "left-hand"), not what remains
-- ("1h left, hand over the gold").
local function isLeftHand(i)
  return tokens[i] == "left" and tokens[i + 1] == "hand" and not BreakBefore(i + 1, true)
end

-- Whether the "1h" or "2h" at tokens[i] is a time. The words are read first and BreakBefore, a
-- string search, only once they fit: "someone in, 2h" and "2h. later" are two thoughts.
local function isTime(i)
  local after = tokens[i + 1]
  if timeAfter[after] and not BreakBefore(i + 1) and not isLeftHand(i + 1) then
    return true
  end
  local first = timeLinks[tokens[i - 1]] and timeStart(i) or i -- most lines pay one lookup, no call
  local before = tokens[first - 1]
  if not timeBefore[before] or BreakBefore(first) or (weaponNouns[after] and not BreakBefore(i + 1)) then
    return false
  end
  if before ~= "for" then
    return true
  elseif wantsHand(first - 1) then
    return false
  elseif amountAsks > MAX_AMOUNT_ASKS then
    return true
  end
  local who = tokens[first - 2]
  return (presence[who] and saysPresent(first - 2)) or not namesWish(i, who)
end

-- Takes the times out of the token buffer, so every step below reads the line without them.
local function hideTimes()
  lineCue, amountAsks, nameAsks = nil, 0, 0
  for i = 1, tokenCount do
    local hidden = timeTokens[tokens[i]]
    if hidden then
      -- No time without one of these beside it: spares most of them the call.
      local before = tokens[i - 1]
      if (timeBefore[before] or timeLinks[before] or timeAfter[tokens[i + 1]]) and isTime(i) then
        tokens[i] = hidden
      end
    end
  end
end

-- What a customer who names a cloth wants made of it, or the one who makes it: the armor slot words and
-- the pieces they leave out. No everyday word ("silk cloth, back in 5"), though "hood" and "vest" beside
-- cloth are pieces; no bag, which is no armor.
local clothPieces = CannotMakeWords.Set([[hood vest cloak cloaks cape capes shirt shirts dress dresses hat hats cap caps sandals slippers
  skirt sash trousers turban armor armour gear set crafter crafters headband headbands mask masks gown gowns kilt kilts
  circlet circlets cord cords britches breeches pantaloons overalls mittens blouse blouses jacket jackets vestment vestments
  wraps shoulderpads epaulets tabard tabards bandana bandanas]])
for word, tag in pairs(Slang.armorTags) do
  if tag == "slot" and not Slang.everydaySlot[word] then
    clothPieces[word] = true
  end
end

local kits = { kit = true, kits = true } -- "heavy armor kit" is no piece

local function wantsPiece()
  for i = 1, tokenCount do
    if clothPieces[tokens[i]] and not (kits[tokens[i + 1]] and not BreakBefore(i + 1, true)) then
      return true
    end
  end

  return false
end

-- "any sleeping bag service?" wants a camp item, not a tailor's bag, and "WTB silk cloth" a material:
-- takes the "bag" or "cloth" out of the token buffer once step 4.2 has read the names, so a recipe called
-- "... Sleeping Bag" still matches and no later step reads gear. "sleeping? bag needed" is two thoughts; a
-- hyphen joins. "LF silk cloth gloves" and "LF belt, have silk cloth" keep their "cloth": without it step 4.4
-- would ask for the armor of the sender's class.
local function hideNonGear()
  local keepsCloth = nil -- until the first cloth, so a line of many is searched once
  for i = 2, tokenCount do
    local token = tokens[i]
    local hidden = nonGearTokens[token]
    if hidden and isNonGear(i) and not BreakBefore(i, true) then
      if token == "cloth" and keepsCloth == nil then
        keepsCloth = wantsPiece()
      end
      if token ~= "cloth" or not keepsCloth then
        tokens[i] = hidden
      end
    end
  end
end

local MAX_BAGS = 8 -- the bags read per line: no request has more, and this bounds the cost

-- "LF plate helm, mats in my bags": takes the customer's own bags out of the token buffer, so step 4.4 reads no
-- wanted piece in them. After step 4.2, where any bag is still the second word a short name needs.
local function hideOwnBags()
  local bags = 0
  for i = 1, tokenCount do
    local token = tokens[i]
    if token == "bag" or token == "bags" then
      bags = bags + 1
      if OwnBag.Kind(i) then
        tokens[i], hasOwnBag = nonGearTokens[token], true
      end
      if bags == MAX_BAGS then
        return
      end
    end
  end
end

-- "My bag is full, need a new one", "anyone trading bags?": puts back the first bag that is the wish after all, once
-- nothing else on the line is one; onlyMats: only one the customer has the mats for. → whether there was one.
local function showWantedBag(onlyMats)
  local wantsNew = not onlyMats and OwnBag.WantsNew(tokenCount)
  for i = 1, tokenCount do
    if tokens[i] == "BAG" or tokens[i] == "BAGS" then
      local kind = OwnBag.Kind(i)
      if kind == "mats" or (kind == "swap" and not onlyMats) or (kind == "full" and wantsNew) then
        tokens[i] = strLower(tokens[i])
        return true
      end
    end
  end
  return false
end

-- Step 4.1: the first item link whose ID is indexed.
local function matchItemLink()
  for k = 1, Tokenizer.itemCount do
    local list = index.itemIndex[itemIDs[k]]
    if list then
      Candidates.FromList(list)
      Candidates.Item(intentToken)
      Candidates.Why(itemIDs[k])
      return true
    end
  end
  return false
end

-- Step 4.3: stat + slot names the best enchant, or the best of the rank next to the stat ("greater
-- stamina to chest"). Like an alias it is only a part of the name, so another profession named in
-- the line beats it ("LF tailor +8 stam to chest"). A pair of a rank nobody has offers no other rank, but the
-- line may hold another pair: "greater agility bracer and superior intellect bracer".
local function takesEnchant(list, statAt)
  if PhraseMatch.IsForeign(list, statAt, statAt) then
    return false
  elseif Candidates.FromBest(list, PhraseMatch.RankNear(statAt, statAt), index.ranksOf) then
    return true
  end
  PhraseMatch.RefuseSlot(statAt, statAt)
  return false
end

local function matchStatSlot()
  local slot, statAt = StatSlot.Find(index, tokens, tokenCount, takesEnchant)
  if slot == nil then
    return false
  end
  Candidates.Item(intentToken)
  Candidates.Why(slot)
  Candidates.Why(tokens[statAt])
  return true
end

-- The tokens of the ask EnchantAsk.Find found: the slot from token slotFrom on, then the stat without a
-- bare number.
local function whyAsk(slotFrom)
  for k = slotFrom, EnchantAsk.slotLast do
    Candidates.Why(tokens[k])
  end
  for k = EnchantAsk.first, EnchantAsk.last do
    if not tonumber(tokens[k]) then
      Candidates.Why(tokens[k])
    end
  end
end

-- Whether no rank word beside the ask rules the enchant of entries out.
local function fitsRank(entries)
  local rank = PhraseMatch.RankNear(EnchantAsk.first, EnchantAsk.last)
  return not rank or Candidates.HasRank(index.ranksOf, entries[1].group, rank)
end

-- Step 4.3 on Forever: a known enchant asked for by amount, stat and slot ("16sp bracer"), unless the line
-- names another profession or a rank word rules the enchant out.
local function matchAsk(entries)
  if PhraseMatch.IsForeign(entries, EnchantAsk.first, EnchantAsk.last) or not fitsRank(entries) then
    return false
  end
  Candidates.FromList(entries)
  Candidates.Item(intentToken)
  whyAsk(EnchantAsk.slotFirst)
  return true
end

-- Whether an ask may become a lead for the enchanter without a recipe: somebody here enchants, and leads by
-- profession are wanted, or a known enchant may be the one asked for (EnchantAsk.isDoubtful).
local function hasEnchanterLead()
  return index.professionWords.enchanter ~= nil and (index.professionWordAlerts or EnchantAsk.isDoubtful)
end

-- An ask that no known enchant gives exactly: the best known one of its stat and slot, else a lead for the
-- enchanter without a recipe (hasEnchanterLead). Not once a rank word refused an enchant
-- (PhraseMatch.RefuseSlot). best: also the exact one, when a rank word ruled it out ("superior 16 sp bracer").
-- → whether it matched, and whether the line asks for an enchant, so for no gear.
local function matchNearAsk(best)
  if PhraseMatch.HasRefusedSlot() or PhraseMatch.IsForeign(ENCHANTER, EnchantAsk.first, EnchantAsk.last) then
    return false, false
  elseif best and matchAsk(best) then
    return true, true
  elseif not hasEnchanterLead() then
    return false, true
  end
  Candidates.Profession(intentToken, CannotMakeWords.ENCHANTING, tokens[EnchantAsk.slotFirst])
  whyAsk(EnchantAsk.slotFirst + 1)
  return true, true
end

-- The sender's armor word and why label, from their class. → armorWord, whyLabel or nil. Handed
-- to step 4.4 as one function value, so a line without an armor slot never pays the API call.
local function senderArmor()
  return ClassArmor.For(FlavorCompat.ClassOf(lineGuid))
end

-- The first rank word right before a word of step 4.4 ("superior boots"), else nil. Everyday words
-- are none ("major head ache"), and punctuation parts the two.
local function slotRank()
  for i = 1, tokenCount - 1 do
    local rank, word = PhraseMatch.RankAt(i), tokens[i + 1]
    if rank and index.wordIndex[word] and not everydaySlot[word] and not BreakBefore(i + 1) then
      return rank
    end
  end
  return nil
end

-- Step 4.4 (WordGroups). hasSet: step 4.2 left several recipes in Candidates. One recipe that
-- lacks the rank asked for ("superior boots" and Green Iron Boots) is a lead for its profession.
local function matchWords(hasSet)
  local hidesNames = hasItemName and not hasSet
  if hidesNames then
    ItemNames.Hide(index, tokenCount)
  end
  local isMatch = WordGroups.Match(index, tokens, tokenCount, intentToken, hasSet, PhraseMatch.why, PhraseMatch.whyCount, senderArmor, BreakBefore)
  if hidesNames then
    ItemNames.Show()
  end
  if not isMatch then
    return false
  end
  if result.kind == "item" then
    local rank = PhraseMatch.refusedRank or slotRank()
    return not rank or Candidates.HasRank(index.ranksOf, result.group, rank) or Candidates.Unclaim()
  end
  return true
end

local NO_SLOTS = {} -- a typo hit has no slot word (R4)
local NO_RECORDS = {}

-- Step 4.5: the typo pass, only after steps 4.1-4.4 found nothing. hasPhrase: step 4.2 kept
-- a hit, which (like a wordIndex or enchant slot word) lets kind-c aliases and one-word full
-- names count; so does a lone hit step 4.2 set aside, which then counts too (§6.2 item 1).
local function matchTypos(hasPhrase)
  local companion = hasPhrase or hasOwnBag or PhraseMatch.HasCompanionWord()
  if TypoPass.Run(index, tokens, tokenCount, companion, PhraseMatch.setAside) == 0 then
    return false
  end
  Candidates.FromRecords(index, TypoPass.records, TypoPass.recordCount, NO_SLOTS, TypoPass.ranks)
  return Candidates.Decide(intentToken, nil, 0, TypoPass.why, TypoPass.whyCount)
end

-- The recipe of a phrase record, asked for by the word at tokens[at].
local function takeRecord(record, at)
  Candidates.FromList(record.entries)
  Candidates.Item(intentToken)
  Candidates.Why(tokens[at])
  return true
end

-- Step 4.3, "fiery" (FieryName): the one word of a name that counts without a second one.
local function matchFiery()
  local record, at = FieryName.Find(index, tokenCount)
  return record ~= nil and takeRecord(record, at)
end

-- What an item called "Enchanted ..." is made of, beside the slot words ("enchanted runecloth bag").
local enchantedMaterials = CannotMakeWords.Set("linen wool woolen silk mageweave runecloth netherweave frostweave thorium leather elementium")

-- Whether the word at tokens[i] is a piece of gear. No armor type, and no everyday word (Slang.everydaySlot, the
-- slot words small talk uses): "mats on hand", "back in 5".
local function isPiece(i)
  local word = tokens[i]
  local isSlot = Slang.wordSet[word] and index.armorTags[word] ~= "type" or CannotMakeWords.slotClass[word]
  return isSlot and not Slang.everydaySlot[word]
end

-- "Cloak enchanted is fine too", "enchanted or not": an enchanted one would do as well, but the piece is the wish. Not
-- "my cloak enchanted is ok": that piece is there already.
local beWords, fineWords = CannotMakeWords.Set("is are"), CannotMakeWords.Set("fine ok okay good cool great")

local function isAlsoFine(i)
  local k = i + 1
  if tokens[i - 2] == "my" then
    return false
  elseif tokens[k] == "or" then
    return tokens[k + 1] == "not" or tokens[k + 1] == "plain"
  end
  local isSaid = beWords[tokens[k]]
  k = isSaid and k + 1 or k
  k = tokens[k] == "also" and k + 1 or k
  return fineWords[tokens[k]] and (isSaid or tokens[k + 1] == "too") or false
end

-- Before step 4.4: "my gloves and cloak enchanted", "robe to be enchanted": a customer who has the pieces wants the
-- enchanter, not the tailor of the cloak. The piece stands right before the word, with no punctuation between.
-- "Cloak and enchanted runecloth bag" goes on to an item's name. Not in a line that names another profession.
local function matchEnchantedPiece()
  local key = index.professionWordAlerts and index.professionWords.enchanter
  for i = 2, key and tokenCount or 0 do
    if tokens[i] == "enchanted" and not BreakBefore(i) then
      local after = not BreakBefore(i + 1) and tokens[i + 1] or nil
      local isItem = after ~= nil and (enchantedMaterials[after] or isPiece(i + 1) or isAlsoFine(i))
      local isGoal = tokens[i - 2] == "to" and (tokens[i - 1] == "be" or tokens[i - 1] == "get")
      local at = isGoal and i - 3 or i - 1
      if not isItem and isPiece(at) and not (isGoal and BreakBefore(i - 2)) and not PhraseMatch.IsForeign(ENCHANTER, at, i) then
        Candidates.Profession(intentToken, key, tokens[i])
        return true
      end
    end
  end
  return false
end

-- Before step 4.4: "enchantment bag" is what chat calls the Big Bag of Enchantment. No alias, since those also
-- match across punctuation. Not in a line that names another profession.
local function matchEnchantmentBag()
  local at = PhraseMatch.EnchantmentBagAt()
  for _, record in ipairs(at and index.nameIndex.big or NO_RECORDS) do
    if record.phrase == "big bag of enchantment" and not PhraseMatch.IsForeign(record.entries, at, at) then
      return takeRecord(record, at)
    end
  end
  return false
end

-- After step 4.6: "enchanting bag and robe". The bag's name asks for no enchanter, and no recipe is both a bag and
-- a robe, so nothing else answers such a line. Nor does "alchemist and enchanting bag" when no alchemist is here.
-- Any bag may do.
local function matchBagBesideGear()
  local at, info = PhraseMatch.bagAt, index.wordInfo.bag
  if at == nil or info == nil then
    return false
  end
  if not Candidates.DecideWord(intentToken, info, NO_RECORDS, 0) then
    return false
  end
  Candidates.Why("bag")
  return true
end

-- Whether step 4.2 hit anything, also a lone hit it set aside, a hit R4 dropped or a blocked name.
local function phraseHit(hasSet)
  if hasSet or PhraseMatch.setAside ~= nil then
    return true
  end
  local dropped, run = PhraseMatch.dropped, PhraseMatch.dropRun
  for i = 1, tokenCount do
    if dropped[i] == run then
      return true
    end
  end
  return false
end

-- Step 4.6: the first profession word, else the first typo hit on a profession word. Once step 4.2 hit
-- anything ("need stealth for my tailor", "superior deflect bracer for my tailor") or the line names gear
-- ("bags for my bs alt"), the customer's own character asks for nothing.
local function matchProfessionWord(hasSet)
  if not index.professionWordAlerts then
    return false
  end
  local professionWords = index.professionWords
  if phraseHit(hasSet) or WordGroups.NamedWant(index, tokens, tokenCount) then
    local key, token = PhraseMatch.FirstNamed(professionWords)
    if key ~= nil then
      Candidates.Profession(intentToken, key, token)
      return true
    end
  else
    for i = 1, tokenCount do
      local key = professionWords[tokens[i]]
      if key ~= nil then
        Candidates.Profession(intentToken, key, tokens[i])
        return true
      end
    end
  end
  if TypoPass.profCount == 0 then
    return false
  end
  local key, token = Candidates.FirstByOrder(TypoPass.profs, TypoPass.profTokens, TypoPass.profCount)
  Candidates.Profession(intentToken, key, token)
  return true
end

-- Step 4.7 ("LF crafter" spec 2026-10-28): the profession word of the sender's armor type, the
-- simplification ClassArmor uses on Classic.
local armorProfession = { plate = "blacksmithing", mail = "leatherworking", leather = "leatherworking", cloth = "tailoring" }
local crafterWords = { crafter = true, crafters = true }
local lfFillerWords = { a = true, any = true, some = true }
-- User ruling 2026-10-28: "crafter for flask", "crafter to make", "crafter who can": the line
-- names something, even when nothing here can read what. "2" and "4" are chat shorthand for to
-- and for ("LF crafter 2 make", "LF crafter 4 my alt").
local namingWords = { ["for"] = true, to = true, who = true, that = true, ["2"] = true, ["4"] = true }
-- "lmk if you can make ...", "how much for ...", "let me know ...": the want may follow, also after a break.
local leadsToWant = { lmk = true, how = true, let = true }
local offerWords = CannotMakeWords.Set("offer offers offering")
-- What else an offer says of the pay ("good tip", "mats and gold"), and the words behind "for" or "to" that name
-- no want: "10g for your time", "to pay 10g".
local payTalk = CannotMakeWords.Set("good nice big decent great fat gold money silver reward and plus time")
local payees = CannotMakeWords.Set("your ur you u time it me pay")

-- Whether the words from tokens[k] on, behind "LF crafter offer", say what is wanted: "5g for torch of light",
-- not "10g pst, back in 5".
local function offersForWant(k)
  while k <= tokenCount and not (namingWords[tokens[k]] and not payees[tokens[k + 1]]) do
    local isPayTalk = payTalk[tokens[k]] or namingWords[tokens[k]]
    local used = isPayTalk and 1 or Talk.AsksNothing(index, k)
    if not used then
      return not everydaySlot[tokens[k]]
    end
    k = k + used
  end

  return k <= tokenCount
end

-- Whether the word after the "crafter" at tokens[at] names what the customer wants: a naming word with
-- no break before it, or one that is no small talk, also when nothing here knows it ("LF crafter torch
-- of light"). Everyday slot words are read by WordGroups.NamedWant.
local function namesWant(at)
  local word = tokens[at + 1]
  if word == nil or leadsToWant[word] or (namingWords[word] and not BreakBefore(at + 1)) then
    return word ~= nil
  elseif offerWords[word] then
    return offersForWant(at + 2)
  end

  return not (everydaySlot[word] or Talk.AsksNothing(index, at + 1))
end

-- The index of a "crafter" token right after an "lf" one (one lfFillerWords word between at
-- most), with nothing but spaces between, else nil. BreakBefore, a string search, is asked only
-- once the words fit.
local function lfCrafterAt()
  for i = 1, tokenCount - 1 do
    if tokens[i] == "lf" then
      local k = lfFillerWords[tokens[i + 1]] and i + 2 or i + 1
      if crafterWords[tokens[k]] and not BreakBefore(i + 1) and (k == i + 1 or not BreakBefore(k)) then
        return k
      end
    end
  end
  return nil
end

-- Step 4.7, only after steps 4.1-4.6 found nothing: "LF crafter" naming no want (no item link,
-- step 4.2 hit, profession word, word step 4.4 knows anywhere in the line, and no word right after "crafter" that
-- names something: namesWant) is a profession lead for the sender's armor type, behind the
-- profession-word setting (user ruling 2026-10-28: the armor guess is for a bare line only).
-- Step 4.4 counted no word on such a line, so it never asked the class: the class lookup here is
-- still the line's only one. The profession is looked up in index.professionWords, so one no
-- character has gives no match, as in step 4.6. Everyday words ("LF crafter, back in 5"), "ring"
-- aside, count only when step 4.4 counted them: a cue word next to them, never across a break
-- (.claude/rules/matcher-adjacent-words.md); a naming word names something only with no break
-- after "crafter" ("LF crafter, for a friend" still leads).
local function matchLfCrafter(hasSet)
  if not index.professionWordAlerts then
    return false
  end
  local at = lfCrafterAt()
  if at == nil or Tokenizer.itemCount > 0 or namesWant(at) then
    return false
  end
  if WordGroups.NamedWant(index, tokens, tokenCount) or phraseHit(hasSet) then
    return false
  end
  local armor, label = senderArmor()
  local key = armor and index.professionWords[armorProfession[armor]]
  if key == nil then
    return false
  end
  Candidates.Profession(intentToken, key, tokens[at])
  Candidates.Why(label)
  return true
end

-- Between steps 4.6 and 4.7 (a named want beats the armor guess): the line writes the name of a
-- recipe the player does not listen to, which is also the short name of one they do ("LFC
-- philosopher's stone", Primal Philosopher's Stone): a lead for the live recipe's profession, never
-- for the item. A one-word short name needs its second word here too.
local function matchBlockedAlias()
  local record = PhraseMatch.blockedAlias
  if record == nil or (index.needsSecondWord[record] and not PhraseMatch.HasCompanionWord()) then
    return false
  end
  Candidates.FromList(record.entries)
  if not Candidates.Decide(intentToken, nil, 0, nil, 0, true) then
    return false
  end
  Candidates.Why(record.phrase)
  return true
end

-- What else a line asks for beside an enchant nobody here gives exactly ("LF 30sp weapon and bag"), when
-- somebody here makes it. A profession word counts only where it names the crafter asked for. Not while an
-- enchant somebody knows may be that one. best: the entries matchNearAsk would take, or nil.
local function matchBesideAsk(best)
  if EnchantAsk.isDoubtful or PhraseMatch.HasRefusedSlot() or PhraseMatch.IsForeign(ENCHANTER, EnchantAsk.first, EnchantAsk.last) then
    return false
  end
  EnchantAsk.Hide(index, tokenCount, hasEnchanterLead() or (best ~= nil and fitsRank(best)))
  local isMatch = matchWords(false) or matchTypos(false) or matchProfessionWord(true)
  EnchantAsk.Show()
  return isMatch and result.prof ~= CannotMakeWords.ENCHANTING
end

local function matchTokens()
  if matchItemLink() then
    return true
  end
  local afterNames = hasNonGear and hideNonGear or nil
  local phrases = PhraseMatch.Run(index, tokenCount, intentToken, afterNames)
  if hasBag then
    hideOwnBags()
  end
  local ask, known = EnchantAsk.Find(index, tokenCount)
  -- "LF 65 spellpower 2h": a short name that only says the stat of an ask ("Greater Spellpower") yields to it,
  -- unless that name may be the enchant asked for.
  local isStat = phrases == "match" and ask ~= nil and not EnchantAsk.isDoubtful and PhraseMatch.IsWithin(EnchantAsk.first, EnchantAsk.last)
  if phrases == "match" and not isStat then
    return true
  end
  local hasSet = phrases == "set"
  if (ask == "exact" and matchAsk(known)) or matchStatSlot() then
    return true
  end
  if hasFiery and not hasSet and matchFiery() then
    return true
  end
  if ask and not hasSet then
    if matchBesideAsk(known) then
      return true
    end
    local isMatch, isEnchant = matchNearAsk(known)
    if isMatch or (isEnchant and not isStat) then
      return isMatch
    end
  end
  if isStat then -- nothing answers the ask, so the name counts after all
    return PhraseMatch.Run(index, tokenCount, intentToken, afterNames) == "match"
  end
  PhraseMatch.HideRefusedSlots()
  if hasEnchantment and not hasSet and matchEnchantmentBag() then
    return true
  end
  if hasEnchanted and not hasSet and matchEnchantedPiece() then
    return true
  end
  if matchWords(hasSet) or matchTypos(hasSet) or matchProfessionWord(hasSet) then
    return true
  end
  -- Two recipes asked for at once ("runecloth boots and runecloth gloves", "minor speed boots and lesser
  -- deflection bracer"): the slot word of one leaves step 4.4 nothing of the other. The names still count.
  if hasSet and PhraseMatch.DecideSet(intentToken) then
    return true
  end
  if matchBagBesideGear() or matchBlockedAlias() then
    return true
  end
  local isOnlyBag = hasOwnBag and not phraseHit(hasSet) and not WordGroups.NamedWant(index, tokens, tokenCount)
  if isOnlyBag and showWantedBag(true) then
    return matchWords(false)
  elseif matchLfCrafter(hasSet) then
    return true
  end
  return isOnlyBag and showWantedBag(false) and matchWords(false)
end

-- Puts back the words that a first read of the line hid (HideRefusedSlots, hideNonGear, hideOwnBags), which the
-- next one hides again where it must. A time stays hidden.
local function showHidden()
  for i = 1, tokenCount do
    local shown = strLower(tokens[i])
    if not timeTokens[shown] then
      tokens[i] = shown
    end
  end
end

local MAX_LEAD_TOKENS, MAX_ITEM_TOKENS = 14, 12

-- Step 4, and once more without the counts and prices glued to words ("Fiery Weaponx3", "bracers5g"). The word
-- before a count may be one intentStop has not seen. What the uncut line gave counts first. Only a recipe beats
-- it ("heavy woolen cloakx2 and gloves" reads as the gloves before the cut), a lead for another profession than
-- its own ("gloves enchantx2" asks the enchanter), or a name the player does not listen to ("white linen shirtx2"
-- is no robe). Else the line is read a third time, since the reads share one result.
-- CutAmounts bounds the length of a line read twice, the two limits that of one read three times: finding
-- recipes by name costs the most.
local function matchLine()
  local isMatch = matchTokens()
  local wasItem = isMatch and result.kind == "item"
  local isLong = isMatch and tokenCount > (wasItem and MAX_ITEM_TOKENS or MAX_LEAD_TOKENS)
  if isLong or not Tokenizer.CutAmounts(misspelled) then
    return isMatch
  end
  local leadProf = isMatch and not wasItem and result.prof or nil
  hasNonGear, hasBag, hasFiery, hasEnchanted, hasEnchantment = true, true, true, true, true
  showHidden()
  local isCutMatch = matchTokens()
  if not isMatch or PhraseMatch.OnlyBlocked() then
    return isCutMatch
  elseif isCutMatch and (result.kind == "item" or (leadProf and result.prof ~= leadProf)) then
    return true
  end
  Tokenizer.RestoreAmounts()
  showHidden()
  return matchTokens()
end

-- Steps 2-4 on the text. → result or nil; lastStop says why.
local function matchText(text)
  if index == nil then
    return stop("noIndex") -- never built: login stopped early or the build raised
  end
  if type(text) ~= "string" then
    return stop("nomatch")
  end
  local lower = Scan(text)
  if lower == nil then
    return stop("prefilter")
  end
  tokenCount = Tokenize(lower)
  local reason = intentStop(lower)
  if reason then
    return stop(reason)
  end
  if hasHours then
    hideTimes()
  end
  if not matchLine() then
    return stop("nomatch")
  end
  Candidates.Finish()
  if index.cannot ~= nil and CannotMake.Judge(index, result) then
    return stop("cannotMake")
  end
  Matcher.lastStop = "match"
  return result
end

-- Steps 2-4 without the gate (only the Settings Test page); never uses a GUID.
function Matcher.MatchUngated(text)
  lineGuid = nil
  return matchText(text)
end

-- Steps 1-4. channelKey: a ScanGate.ChannelKey value ("trade", "services", ...).
function Matcher.Match(channelKey, text, sender, guid)
  if index == nil or not index.channelEnabled[channelKey] then
    return stop("channel")
  end
  if issecretvalue(text) or issecretvalue(sender) then
    return stop("secret")
  end
  local key = Normalize(sender)
  if key ~= nil and key == index.ownName then
    return stop("self")
  end
  lineGuid = guid
  return matchText(text)
end

ns.Matcher = Matcher
return Matcher
