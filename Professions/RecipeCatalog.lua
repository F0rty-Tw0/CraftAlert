local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local TableKit = ns.TableKit or require("CraftAlert.Core.TableKit")
local PlayerName = ns.PlayerName or require("CraftAlert.Core.PlayerName")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Lookup = ns.CannotMakeLookup or require("CraftAlert.Model.CannotMakeLookup")

-- The recipes the game lists, and the doubts about what the logged-in character can make (spec
-- cannot-make §5). The one writer of db.catalog; its shape is in Persistence/CatalogShape.
--   list    every recipe of a profession, known or not. Kept only where the check is on (Forever in
--           English) and only current: a list of another game build counts as no list.
--   marks   `learnt[recipeID]`: learned, maybe not stored yet, so it counts as makeable. While nobody
--           can name it, all professions of the character are in doubt (Model/CannotMakeKnown).
--           `professions[key].unsure`: Craft Alert may not know all the character can make, so
--           nothing of that profession is silenced. Kept on Forever in any language, also for a
--           character that is switched off: either can change later, and the doubt must be there.
-- A missing mark silences a request the player could fill, so every unclear case sets one.
-- Before Configure, and on every other flavor, nothing here does anything.
local RecipeCatalog = {}

local pairs = pairs
local next = next
local type = type

local ENCHANTING = Words.ENCHANTING
-- Cooking, First Aid, Fishing, Mining (Smelting) and a rogue's Poisons: Craft Alert stores no recipe of these.
local OTHER = { [185] = true, [129] = true, [356] = true, [186] = true, [40] = true }

---@type table|nil
local db = nil

function RecipeCatalog.Configure(savedDb)
  db = savedDb
end

-- The saved list of the profession when it is of the running game build, else nil.
local function currentList(professionKey)
  local list = db and db.catalog and db.catalog[professionKey]
  return list and list.build == FlavorCompat.GameBuild() and list or nil
end

-- Only enchants need a text: it gives the amounts that customers ask for.
local function enchantingList()
  return Lookup.IsOn() and currentList(ENCHANTING) or nil
end

local function isEnchant(list, recipeID)
  local name = list.names[recipeID]
  return name ~= nil and Words.EnchantParts(name) ~= nil
end

-- The record of the logged-in character, or nil: other flavors, and a character without a crafting
-- profession.
---@return table|nil
local function ownCharacter()
  return FlavorCompat.isForever and db and db.characters[PlayerName.Own()] or nil
end

local function markAllUnsure(character)
  for _, profession in pairs(character.professions) do
    profession.unsure = true
  end
end

-- → a copy of `old` with the rows of `new` on top.
local function merge(old, new)
  local merged = TableKit.CopyMap(old or {})
  for recipeID, value in pairs(new) do
    merged[recipeID] = value
  end
  return merged
end

-- names = { [recipeID] = name } and items = { [recipeID] = itemID it makes } or nil, from a finished
-- walk. A current list keeps its texts and gets both merged into new tables, since a job may still read
-- the old ones. Any other list is replaced whole: another build can have changed names and texts.
function RecipeCatalog.Save(professionKey, names, items)
  local build = FlavorCompat.GameBuild()
  if db == nil or build == nil or not Lookup.IsOn() then
    return
  end
  local old = currentList(professionKey)
  local allItems = merge(old and old.items, items or {})
  db.catalog = db.catalog or {}
  db.catalog[professionKey] = {
    build = build,
    names = merge(old and old.names, names),
    texts = old and old.texts or {},
    items = next(allItems) and allItems or nil,
  }
end

-- The listed enchants without a saved text, sorted by ID. Known ones too: the check compares the
-- amount asked for with what they give.
function RecipeCatalog.MissingTexts()
  local missing = {}
  local list = enchantingList()
  if list == nil then
    return missing
  end
  for recipeID in pairs(list.names) do
    if list.texts[recipeID] == nil and isEnchant(list, recipeID) then
      missing[#missing + 1] = recipeID
    end
  end
  table.sort(missing)
  return missing
end

-- → whether the text was saved. One the game still loads is refused: its amounts are wrong. The
-- caller starts the lookup job, once after all its texts.
function RecipeCatalog.SaveText(recipeID, text)
  local list = enchantingList()
  if list == nil or not isEnchant(list, recipeID) or not Words.IsLoaded(text) then
    return false
  end
  list.texts[recipeID] = text
  return true
end

-- For every NEW_RECIPE_LEARNED, in an instance too. An ID that is secret or no number does not say
-- which profession grew, so all of them become unsure. The secret test comes first: a secret value
-- cannot be inspected. The lookup is dropped at once, since it may silence the learned recipe.
function RecipeCatalog.NoteLearned(recipeID)
  local character = ownCharacter()
  if character == nil then
    return
  end
  if FlavorCompat.issecretvalue(recipeID) or type(recipeID) ~= "number" then
    markAllUnsure(character)
  else
    character.learnt = character.learnt or {}
    character.learnt[recipeID] = true
  end
  Lookup.Drop()
end

local function isListed(recipeID)
  for professionKey in pairs(db and db.catalog or {}) do
    local list = currentList(professionKey)
    if list and list.names[recipeID] then
      return true
    end
  end
  return false
end

-- An empty stored name, which an older version could store, names nothing.
local function isStoredWithName(character, recipeID)
  local recipe = character.recipes[recipeID]
  return recipe ~= nil and recipe.name ~= ""
end

local function hasName(character, recipeID)
  return isStoredWithName(character, recipeID) or isListed(recipeID)
end

-- After NoteLearned, once the recipe had its chance to be stored. `learnt` holds only an ID; when
-- neither the character's recipes nor a current list names it, nobody can tell what the character
-- can make now, so all professions become unsure. NoteLearned already did that for a secret ID.
-- guessed: the recipe was stored under the open window's profession though the game named none for it
-- (ModernReader.LearnKey), so it may be of any other, and only a list can tell.
function RecipeCatalog.CheckListed(recipeID, guessed)
  local character = ownCharacter()
  if character == nil or FlavorCompat.issecretvalue(recipeID) then
    return
  end
  if isListed(recipeID) or (not guessed and hasName(character, recipeID)) then
    return
  end
  markAllUnsure(character)
  Lookup.Drop()
end

-- The learned recipes of the logged-in character that nobody can name, sorted by ID. While there is one
-- that is not muted, all its professions are in doubt: the caller asks the game what each belongs to and
-- calls ForgetOther.
function RecipeCatalog.NamelessLearnt()
  local nameless = {}
  local character = ownCharacter()
  for recipeID in pairs(character and character.learnt or {}) do
    if not hasName(character, recipeID) then
      nameless[#nameless + 1] = recipeID
    end
  end
  table.sort(nameless)
  return nameless
end

local function dropLearnt(character, recipeID)
  local learnt = character.learnt
  learnt[recipeID] = nil
  if next(learnt) == nil then
    character.learnt = nil
  end
end

-- professionKey: what the game says the recipe belongs to, or nil. → whether that is a profession
-- Craft Alert stores nothing of; the recipe then leaves no doubt, so its `learnt` mark goes. The
-- present lookup only silences too little until the new one is ready, so it stays.
function RecipeCatalog.ForgetOther(recipeID, professionKey)
  if db == nil or not FlavorCompat.isForever or FlavorCompat.issecretvalue(recipeID) or not OTHER[professionKey] then
    return false
  end
  local character = ownCharacter()
  if character and character.learnt and character.learnt[recipeID] then
    dropLearnt(character, recipeID)
    Lookup.Request()
  end
  return true
end

-- Clears the `learnt` marks of the logged-in character that its own recipes hold by now, with a name.
-- A muted recipe is stored too: from here on the player's choice counts.
function RecipeCatalog.ClearStored()
  local character = ownCharacter()
  if character == nil or character.learnt == nil then
    return
  end
  for recipeID in pairs(character.learnt) do
    if isStoredWithName(character, recipeID) then
      dropLearnt(character, recipeID)
    end
  end
end

-- Sets and clears the marks after a finished walk of the window of job.key (fields: ReadJob).
-- job.named: at least one recipe's own lookup named the window's profession; without it all recipes
-- of the walk may be left over from the window before. job.incomplete: the character may be able to make
-- something of this profession that is not stored (ReadJob.New lists the causes).
-- A profession in job.firstRead is now `read` for the first time. It is unsure when its own window
-- was not walked, when that walk was not named, or when a recipe was learned during it: the walk may have
-- passed that recipe, and its mark can be gone with a record removed meanwhile. An incomplete walk makes
-- its profession unsure even when it was read before: a recipe learned while the addon was off has no
-- `learnt` mark either. Only a complete walk that found a learned recipe of its own window, was named and
-- had nothing learned during it ends a doubt.
function RecipeCatalog.Settle(job)
  if db == nil or not FlavorCompat.isForever then
    return
  end
  RecipeCatalog.ClearStored()
  local professions = db.characters[job.charKey].professions
  for professionKey in pairs(job.firstRead) do
    local isWalked = professionKey == job.key and job.named
    if not isWalked or job.learnedDuring then
      professions[professionKey].unsure = true
    end
  end
  if job.incomplete then
    professions[job.key].unsure = true
  elseif job.readKeys[job.key] and job.named and not job.learnedDuring then
    professions[job.key].unsure = nil
  end
end

ns.RecipeCatalog = RecipeCatalog
return RecipeCatalog
