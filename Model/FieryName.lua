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

local find = string.find
local tokens, BreakBefore = Tokenizer.tokens, Tokenizer.BreakBefore
local NO_RECORDS = {}
local slotClass = CannotMakeWords.slotClass

local weaponClass = { weapon = true, ["1h"] = true, ["2h"] = true, blade = true, offhand = true }
-- Two of them, and the everyday names of a sword and a mace, which slotClass leaves out. No bow, gun or wand: the
-- enchant goes on none of those.
local meleeWeapons = {
  weapons = true,
  swords = true,
  axes = true,
  maces = true,
  staves = true,
  polearms = true,
  blade = true,
  blades = true,
  hammer = true,
  hammers = true,
}
local joining = { ["and"] = true, ["or"] = true, onto = true, main = true, off = true }

-- Whether the word at tokens[k], next to "fiery", leaves it the enchant: no word at all, an enchanting word,
-- a weapon or small talk.
local function isBeside(index, k)
  local token = tokens[k]
  return token == nil
    or joining[token] == true
    or weaponClass[slotClass[token]] == true
    or meleeWeapons[token] == true
    or index.professionWords[token] ~= nil
    or Talk.AsksNothing(index, k) ~= nil
end

-- The position behind a count that starts at tokens[k], read in the direction of step: "x2", "2x", "2", "x 2"
-- or "2 x"; or k when there is none. One digit: "10 fiery" and "fiery 80" are other things.
local function pastCount(k, step)
  local token, second = tokens[k], tokens[k + step]
  if not (token and (token == "x" or find(token, "^x?%d$") or find(token, "^%dx$"))) then
    return k
  end
  local isPair = second and (token == "x" and find(second, "^%d$") or (second == "x" and find(token, "^%d$")))
  if isPair and not BreakBefore(step > 0 and k + 1 or k) then
    return k + 2 * step
  end
  return token == "x" and k or k + step
end

-- Whether what stands from tokens[k] on, next to "fiery", leaves it the enchant: a break, a word of isBeside, or
-- one of the two behind a count ("LF fiery x2", "need 2 fiery"). step: 1 behind "fiery", -1 before it.
local function isFree(index, k, step)
  local gap = step > 0 and 0 or 1 -- BreakBefore(k + gap) is the gap on the side of "fiery"
  if BreakBefore(k + gap) or isBeside(index, k) then
    return true
  end
  local past = pastCount(k, step)
  return past ~= k and (BreakBefore(past + gap) or isBeside(index, past))
end

-- Whether the word at tokens[k] is gear that no weapon enchant goes on. An everyday word ("be back soon", "i head
-- to org", "hand mats over") is none: next to "fiery" isFree stops it.
local function isOtherGear(index, k)
  local token = tokens[k]
  local class = slotClass[token]
  if Slang.everydaySlot[token] then
    return false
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
  if at == nil or not (isFree(index, at - 1, -1) and isFree(index, at + 1, 1)) then
    return nil
  end
  for _, record in ipairs(index.nameIndex.fiery or NO_RECORDS) do
    if record.phrase == "fiery weapon" and not PhraseMatch.IsForeign(record.entries, at, at) then
      return record, at
    end
  end
  return nil
end

ns.FieryName = FieryName
return FieryName
