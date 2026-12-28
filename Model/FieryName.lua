local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Slang = ns.Slang or require("CraftAlert.Model.Slang")
local Tokenizer = ns.Tokenizer or require("CraftAlert.Model.Tokenizer")
local PhraseMatch = ns.PhraseMatch or require("CraftAlert.Model.PhraseMatch")
local CannotMakeWords = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Talk = ns.CannotMakeTalk or require("CraftAlert.Model.CannotMakeTalk")

-- "LF Fiery, have mats 75s tip": the one word "fiery" means the enchant Fiery Weapon when somebody here knows
-- it. The user made this word an exception (2026-12-28) to the rule that one word of a name counts only
-- beside a second one. Other things are fiery too ("fiery core", "fiery plate gauntlets", a tailor's Fiery
-- Belt), so every word next to it must be small talk or about a weapon.
local FieryName = {}

local tokens, BreakBefore = Tokenizer.tokens, Tokenizer.BreakBefore
local slotClass = CannotMakeWords.slotClass

local weaponClass = { weapon = true, ["1h"] = true, ["2h"] = true, blade = true, offhand = true }
local joining = { ["and"] = true, ["or"] = true, onto = true, main = true, off = true }

-- Whether the word at tokens[k], next to "fiery", leaves it the enchant: no word at all, an enchanting word,
-- a weapon or small talk.
local function isBeside(index, k)
  local token = tokens[k]
  return token == nil
    or joining[token] == true
    or weaponClass[slotClass[token]] == true
    or index.professionWords[token] ~= nil
    or Talk.AsksNothing(index, k) ~= nil
end

-- Whether the word at tokens[k] is gear that no weapon enchant goes on. "back in 5" and "main hand" are none.
local function isOtherGear(index, k)
  local token = tokens[k]
  local class = slotClass[token]
  if token == "hand" and Slang.HandWord(tokens, k, BreakBefore) ~= "hand" then
    return false
  elseif Slang.everydaySlot[token] then
    return Talk.ChatPhrase(k) == nil
  end
  return (class ~= nil and not weaponClass[class]) or index.armorTags[token] ~= nil or token == "bag" or token == "bags"
end

-- → the record of Fiery Weapon and the index of the "fiery" that asks for it, or nil.
function FieryName.Find(index, count)
  local at = nil
  for k = 1, count do
    if tokens[k] == "fiery" and at == nil then
      at = k
    elseif isOtherGear(index, k) then
      return nil
    end
  end
  if at == nil or not ((at == 1 or BreakBefore(at) or isBeside(index, at - 1)) and (BreakBefore(at + 1) or isBeside(index, at + 1))) then
    return nil
  end
  for _, record in ipairs(index.nameIndex.fiery or {}) do
    if record.phrase == "fiery weapon" and not PhraseMatch.IsForeign(record.entries, at, at) then
      return record, at
    end
  end
  return nil
end

ns.FieryName = FieryName
return FieryName
