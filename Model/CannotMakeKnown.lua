local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local TableKit = ns.TableKit or require("CraftAlert.Core.TableKit")
local RealmTag = ns.RealmTag or require("CraftAlert.Model.RealmTag")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")

-- For the build of CannotMakeLookup only: what the enabled characters in scope (the ones the index
-- counts) can make, which professions are in doubt, and what the known enchants give. Whatever is
-- missed here silences a request the player could fill, so every unclear case counts as known or
-- as a doubt. The pause may yield, so saved tables are walked over a copy of their keys, and a key
-- that is gone by then is skipped.
local CannotMakeKnown = {}

local pairs, ipairs = pairs, ipairs
local near = Words.near

local ENCHANTING = Words.ENCHANTING
local IMPORT_SECONDS = 604800 -- an imported recipe list is trusted for 7 days

-- A recipe's name and profession: from the current list, else as the character stored them. The
-- stored name can be in another language, which would hide what an enchant gives. An empty one, which
-- an older version could store, names nothing.
local function nameOf(lists, id, recipe)
  for prof, listed in pairs(lists) do
    local name = listed.names[id]
    if name then
      return name, prof
    end
  end
  if recipe and recipe.name ~= "" then
    return recipe.name, recipe.prof
  end
  return nil
end

local function addKnown(book, id, name, prof)
  if not book.live[id] then
    local phrase = Words.Normalize(name)
    book.live[id], book.live[phrase] = true, true
    book.known[#book.known + 1] = { id = id, name = name, phrase = phrase, prof = prof }
  end
end

-- `learnt` holds recipes that a character learned and that may not be in `recipes` yet. Its keys
-- are copied before the first pause: a window walk that ends during the build stores the recipe and
-- clears the mark, and the copied recipe keys lack it. → the professions with a stored recipe, those
-- with a stored one that nothing names, and whether a learned recipe has no name by the time it is
-- looked up, so that nobody can tell what it is. A muted one leaves no doubt: the player's choice counts.
local function readRecipes(book, lists, character, pause)
  local recipes, stored, unnamed, hasNameless = character.recipes or {}, {}, {}, false
  local learntKeys = TableKit.KeysOf(character.learnt or {})
  for _, id in ipairs(TableKit.KeysOf(recipes)) do
    local recipe = recipes[id]
    if recipe then
      stored[recipe.prof or 0] = true
      local name, prof = nameOf(lists, id, recipe)
      if name == nil then
        unnamed[recipe.prof or 0] = not recipe.muted or unnamed[recipe.prof or 0]
      elseif recipe.muted then
        book.muted[id] = { name = name, prof = prof, muted = true }
      else
        addKnown(book, id, name, prof)
      end
    end
    pause()
  end
  for _, id in ipairs(learntKeys) do
    local recipe = recipes[id]
    local name, prof = nameOf(lists, id, recipe)
    local muted = recipe and recipe.muted
    if name == nil then
      hasNameless = hasNameless or not muted
    elseif not muted then
      addKnown(book, id, name, prof)
    end
    pause()
  end
  return stored, unnamed, hasNameless
end

-- A date in the future says nothing about the age of the import.
local function isStale(character, now)
  local importedAt = character.importedAt
  return importedAt == nil or importedAt > now or now - importedAt > IMPORT_SECONDS
end

-- A profession is in doubt when Craft Alert may not know all this character can make of it: its
-- window was never read, it is marked `unsure`, a stored recipe of it has no name, the character
-- learned a recipe without a name (it may be of any of its professions, whatever a walk cleared
-- since), or the character is an import that is undated, too old, or without a single recipe of it (an
-- import says `read` for every profession).
-- `read` and `unsure` are noted before the first pause, as a walk may clear the mark during the build.
local function readCharacter(book, lists, character, now, pause)
  local unread = {}
  for prof, record in pairs(character.professions or {}) do
    unread[prof] = record.read ~= true or record.unsure == true
  end
  local imported = character.source == "import"
  local stale = imported and isStale(character, now)
  local stored, unnamed, hasNameless = readRecipes(book, lists, character, pause)
  local allInDoubt = stale or hasNameless
  for prof, isUnread in pairs(unread) do
    local unknown = unnamed[prof] or (imported and not stored[prof])
    book.has[prof] = true
    if allInDoubt or isUnread or unknown then
      book.doubt[prof] = true
    end
  end
end

-- lists = { [professionKey] = saved list of this game build }. → book:
--   known   list of { id, name, phrase, prof }: what someone can make; phrase is the normalized name
--   live    [recipeID] and [phrase] -> true for the same recipes
--   muted   [recipeID] -> { name, prof, muted = true }; one that is also in live can be made
--   has     [professionKey] -> true: an enabled character has it
--   doubt   [professionKey] -> true: it must never silence
function CannotMakeKnown.Read(db, lists, now, pause)
  local book = { known = {}, live = {}, muted = {}, has = {}, doubt = {} }
  local characters = db.characters or {}
  for _, key in ipairs(TableKit.KeysOf(characters)) do
    local character = characters[key]
    if character and character.enabled ~= false and RealmTag.InScope(db, key) then
      readCharacter(book, lists, character, now, pause)
    end
  end
  return book
end

local function offerAmounts(offered, slot, text)
  local amounts = offered.amounts[slot]
  Words.EachLoose(text, function(stat, n)
    amounts[stat] = amounts[stat] or {}
    amounts[stat][n] = true
    offered.exact[stat] = offered.exact[stat] or {}
    offered.exact[stat][n] = true
  end)
end

-- What the known enchants give. → offered:
--   slots   every slot with a known enchant
--   ranks   [slot][content word][rank] -> true
--   amounts [slot][family][amount] -> true
--   exact   [family][amount] -> true, on any slot
--   blind   [slot] -> true, and blind.any: a known enchant there has no text yet
function CannotMakeKnown.Offered(known, texts, pause)
  local offered = { slots = {}, ranks = {}, amounts = {}, exact = {}, blind = {} }
  for _, row in ipairs(known) do
    local slot, suffix = nil, nil
    if row.prof == ENCHANTING then
      slot, suffix = Words.EnchantParts(row.name)
    end
    if slot then
      if offered.ranks[slot] == nil then
        offered.ranks[slot], offered.amounts[slot] = {}, {}
        offered.slots[#offered.slots + 1] = slot
      end
      local ranks = offered.ranks[slot]
      local rank, core = Words.RankOf(suffix)
      for _, word in ipairs(core) do
        ranks[word] = ranks[word] or {}
        ranks[word][rank or Words.BASE_TIER] = true
      end
      local text = texts and texts[row.id]
      if Words.IsLoaded(text) then
        offerAmounts(offered, slot, text)
      else
        offered.blind[slot], offered.blind.any = true, true
      end
    end
    pause()
  end
  return offered
end

-- Whether a known enchant in one of slots gives exactly n of the family (the user's rule, 2026-12-28: a
-- stronger one does not count); one without a text does not count either.
function CannotMakeKnown.Gives(offered, slots, stat, n)
  for _, slot in ipairs(slots) do
    local amounts = offered.amounts[slot]
    for _, other in ipairs(amounts and near[stat] or {}) do
      if amounts[other] and amounts[other][n] then
        return true
      end
    end
  end
  return false
end

-- Whether a known enchant in one of slots has no text yet, so nobody can tell what it gives.
function CannotMakeKnown.IsBlind(offered, slots)
  for _, slot in ipairs(slots) do
    if offered.blind[slot] then
      return true
    end
  end
  return false
end

-- The same as Gives for an amount asked for: true as well when a known enchant of these slots has no text yet.
function CannotMakeKnown.AmountMet(offered, slots, stat, n)
  return CannotMakeKnown.IsBlind(offered, slots) or CannotMakeKnown.Gives(offered, slots, stat, n)
end

-- Whether a known enchant in one of slots shares a content word with the name asked for, at exactly the
-- rank tier; nil means any rank.
function CannotMakeKnown.NameMet(offered, slots, tier, core)
  for _, slot in ipairs(slots) do
    local ranks = offered.ranks[slot] or {}
    for _, word in ipairs(core) do
      local known = ranks[word]
      if known and (tier == nil or known[tier]) then
        return true
      end
    end
  end
  return false
end

ns.CannotMakeKnown = CannotMakeKnown
return CannotMakeKnown
