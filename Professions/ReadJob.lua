local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local ProfessionList = ns.ProfessionList or require("CraftAlert.Professions.ProfessionList")
local RecipeStore = ns.RecipeStore or require("CraftAlert.Professions.RecipeStore")
local ChatPrint = ns.ChatPrint or require("CraftAlert.Core.ChatPrint")
local Localization = ns.Localization or require("CraftAlert.Core.Localization")
local Index = ns.Index or require("CraftAlert.Model.Index")
local Lookup = ns.CannotMakeLookup or require("CraftAlert.Model.CannotMakeLookup")
local RecipeCatalog = ns.RecipeCatalog or require("CraftAlert.Professions.RecipeCatalog")
local RecipeTexts = ns.RecipeTexts or require("CraftAlert.Professions.RecipeTexts")

-- The steps of ModernReader's Slicer job "read" (spec 2026-10-22 §4.2): phase 1 stores one
-- recipe per step, phase 2 drops one foreign recipe per step. ModernReader owns the window
-- state and the storing helpers; it hands them in as `ops` so this file holds the walk, in
-- Finish the only-newest rule that follows it, and in Publish what a finished walk sets off: the
-- saved list, the doubt marks, the enchant texts and the index or lookup build (spec cannot-make
-- §6.1). A cut-off walk does none of that; its notes stay in the job for the resume. CancelRebuild
-- serves ClassicReader's jobs too.
local ReadJob = {}

local ipairs, pairs, next, type = ipairs, pairs, next, type

-- base: { db, charKey, key, recipeIDs, ops = { usableInfo, storeKey, readFields, outputItem, store,
-- professionInfo } }. → the base table, with the walk's counters added (`lineless`: a stored
-- recipe had no expansion line; `newIDs`: the recipes this read stored first) and, for Publish:
--   noteListed  the "nobody here can make it" check is on, so the walk notes unlearned recipes too
--   listed      [recipeID] -> name: every recipe whose own lookup named the window's profession,
--               learned or not
--   listedItems [recipeID] -> the ID of the item it makes, for those of `listed` that make one
--   firstRead   [professionKey] -> true: Finish set its `read` for the first time
--   dropped     [recipeID] -> true: phase 2 dropped it, so isIntact does not miss it
--   changing    the game said during the walk that its list is changing (Forever only)
--   incomplete  the character may be able to make something of the window's profession that the walk did
--               not store, so RecipeCatalog.Settle puts that in doubt. The causes, the first four on
--               Forever only, as only there a doubt makes up for them (spec cannot-make §5.2):
--               a learned recipe has no name yet; the game gives nothing for a listed ID, so nobody
--               knows whether it is learned (both: usableInfo); see isUnplaced; `changing`: `learned`
--               may be old; a recipe the walk stored is gone at its end (isIntact)
function ReadJob.New(base)
  base.phase = 1
  base.cursor = 1
  base.stored = 0
  base.pendingBind = 0
  base.anyChanged = false
  base.readKeys = {}
  base.named = false
  base.lineless = false
  base.storedIDs = {}
  base.newIDs = {}
  base.ms = 0
  base.steps = 0
  base.noteListed = Lookup.IsOn()
  base.listed = {}
  base.listedItems = {}
  base.firstRead = {}
  base.dropped = {}
  base.changing = false
  base.incomplete = false
  return base
end

-- Whether the game is still rebuilding the window's list.
function ReadJob.IsListChanging(api)
  local changing = api.IsDataSourceChanging
  return type(changing) == "function" and changing() == true
end

-- Called when the walk starts or goes on, and at each step.
function ReadJob.NoteChanging(job, api)
  if FlavorCompat.isForever and ReadJob.IsListChanging(api) then
    job.changing, job.incomplete = true, true
  end
end

-- Whether the character still has every recipe the walk stored. "Remove character" and a profession
-- dropped meanwhile take them away. The recipes are asked for and not their table, since
-- ProfessionList.Refresh can give the character a new record.
local function isIntact(job)
  local character = job.db.characters[job.charKey]
  for _, recipeID in ipairs(job.storedIDs) do
    if not job.dropped[recipeID] and (character == nil or character.recipes[recipeID] == nil) then
      return false
    end
  end
  return true
end

-- Whether a running or cut-off walk may go on. Else only a new walk can find what this one missed.
function ReadJob.CanGoOn(job)
  return not job.changing and isIntact(job)
end

-- Whether a finished walk missed nothing.
local function isSettled(job)
  local missedSome = job.lineless or job.learnedDuring or job.incomplete
  return job.named and not missedSome
end

-- Asked at an open of the window, for its last finished walk: whether it need not walk again. The
-- profession can have a new record since (isIntact), and that one can hold the same recipes again from a
-- walk that was cut off, so it is not `read`, or be `read` with only a leftover of another window in it.
function ReadJob.IsUpToDate(job)
  local record = job.db.characters[job.charKey].professions[job.key]
  local isSure = record.read and not record.unsure
  return isSettled(job) and isSure and isIntact(job)
end

-- The recipe IDs saved under a profession, copied so the walk never reads the live table.
local function recipeIDsOf(character, key)
  local ids = {}
  for recipeID, recipe in pairs(character.recipes) do
    if recipe.prof == key then
      ids[#ids + 1] = recipeID
    end
  end
  return ids
end

ReadJob.RecipeIDsOf = recipeIDsOf

-- Notes a recipe for the saved list of the window's profession, only when its own lookup named that
-- one. Any other can be a leftover of the window before, also one whose data has not loaded, though it
-- is stored under the window: a name on the wrong list stays there and can silence a request, while a
-- missing one only alerts.
local function noteListed(job, api, recipeID, name, ownNamed)
  if job.noteListed and ownNamed then
    job.listed[recipeID] = name
    job.listedItems[recipeID] = job.ops.outputItem(api, recipeID)
  end
end

-- Whether a learned recipe is stored under another profession of the character while its own lookup did
-- not say where it belongs (storeKey fell back to the window). Moved on that guess, an enchant would
-- count as another profession's and hide what it answers; so it stays, and the window is in doubt.
local function isUnplaced(job, character, recipeID, professionKey, ownNamed)
  local old = character.recipes[recipeID]
  local isGuess = professionKey == job.key and not ownNamed
  local isElsewhere = old ~= nil and old.prof ~= professionKey and character.professions[old.prof] ~= nil
  return FlavorCompat.isForever and isGuess and isElsewhere
end

-- Phase 1 unit: stores the recipe at the cursor when it is worth storing. Marks the job
-- `named` when the own lookup of a learned recipe named the window's profession. An unlearned one
-- is only noted, and where nothing is noted it is dropped before its profession lookup.
local function readRecipe(job, api, character)
  local ops = job.ops
  local recipeID = job.recipeIDs[job.cursor]
  if recipeID == nil then -- the list was empty
    return
  end
  local info, unclear = ops.usableInfo(api, recipeID, not job.noteListed)
  job.incomplete = job.incomplete or unclear
  if not info then
    return
  end
  local professionKey, ownNamed, profInfo = ops.storeKey(job.charKey, recipeID, job.key)
  noteListed(job, api, recipeID, info.name, ownNamed)
  if not info.learned then
    return
  end
  job.named = job.named or ownNamed
  if not professionKey then
    return
  end
  if isUnplaced(job, character, recipeID, professionKey, ownNamed) then
    job.incomplete = true
    return
  end
  local fields = ops.readFields(api, recipeID, info, profInfo)
  job.lineless = job.lineless or fields.line == nil
  local isNew = character.recipes[recipeID] == nil
  local changed, unknownBind = ops.store(character.recipes, recipeID, fields, professionKey)
  job.stored = job.stored + 1
  job.anyChanged = job.anyChanged or changed
  job.pendingBind = job.pendingBind + (unknownBind and 1 or 0)
  job.readKeys[professionKey] = true
  job.storedIDs[#job.storedIDs + 1] = recipeID
  if isNew then
    job.newIDs[#job.newIDs + 1] = recipeID
  end
end

-- Phase 2 unit: drops the saved recipe at the cursor when it is tagged with the window's
-- profession but its own lookup names a profession the character does not store. Only a
-- parented answer counts: a recipe the lookup does not resolve, or answers with a bare skill
-- line, is kept.
local function dropForeignRecipe(job, character)
  local recipeID = job.foreignIDs[job.cursor]
  local recipe = character.recipes[recipeID]
  if recipe == nil or recipe.prof ~= job.key then
    return
  end
  local info = job.ops.professionInfo(recipeID)
  local own = info and info.parentProfessionID
  local named = own ~= nil and own ~= 0 and own ~= job.key
  if named and not ProfessionList.IsStored(job.db, job.charKey, own) then
    character.recipes[recipeID] = nil
    job.dropped[recipeID] = true
    job.anyChanged = true
  end
end

-- Moves the cursor on; phase 2 starts after the last recipe, only when some recipe's own
-- lookup named the window's profession: a lookup that resolves nothing (not loaded, or a
-- shape this code does not read) must never empty the saved data. → whether the job is done.
local function advance(job, character)
  job.cursor = job.cursor + 1
  if job.phase == 2 then
    return job.cursor > #job.foreignIDs
  end
  if job.cursor <= #job.recipeIDs then
    return false
  end
  if not job.named then
    return true
  end
  job.phase, job.cursor, job.foreignIDs = 2, 1, recipeIDsOf(character, job.key)
  return #job.foreignIDs == 0
end

-- Runs one unit of the walk. → whether the job is done.
function ReadJob.Step(job, api)
  local clock = _G["debugprofilestop"]
  local started = clock()
  local character = job.db.characters[job.charKey]
  ReadJob.NoteChanging(job, api)
  if job.phase == 1 then
    readRecipe(job, api, character)
  else
    dropForeignRecipe(job, character)
  end
  local done = advance(job, character)
  job.steps = job.steps + 1
  job.ms = job.ms + (clock() - started)
  return done
end

-- Mutes the recipes this read first stored when their line is not `newest`. → whether any changed.
local function muteNewOlder(job, recipes, professionKey, newest)
  local changed = false
  for _, recipeID in ipairs(job.newIDs) do
    local recipe = recipes[recipeID]
    local older = recipe and recipe.prof == professionKey and recipe.line ~= nil and recipe.line ~= newest
    if older and not recipe.muted then
      recipe.muted = true
      changed = true
    end
  end
  return changed
end

-- Only the newest expansion line alerts. A first sight of a line, or a newer line than the
-- saved one, mutes every older recipe (the notice says so once); the same newest line mutes
-- just the recipes this read newly stored, so the player's own picks stay. A saved line with no
-- recipe left cannot be told "replaced", so it gets no notice. → whether any recipe changed.
local function applyNewest(job, professionKey)
  local character = job.db.characters[job.charKey]
  local recipes, record = character.recipes, character.professions[professionKey]
  local newest = RecipeStore.NewestLine(recipes, professionKey)
  if newest == nil then
    return false
  end
  local saved = record.newestLine
  record.newestLine = newest
  if saved == nil then
    return RecipeStore.OnlyNewest(recipes, professionKey, newest) > 0
  end
  if saved == newest or RecipeStore.LineRank(recipes, professionKey, saved) == nil then
    return muteNewOlder(job, recipes, professionKey, newest)
  end
  local changed = RecipeStore.OnlyNewest(recipes, professionKey, newest) > 0
  local expansion = RecipeStore.ExpansionName(newest) or Localization.Text("the newest expansion")
  ChatPrint.Line(Localization.Text("%s now alerts only for %s recipes.", record.name or "", expansion))
  return changed
end

-- Marks read only the professions that got a recipe, and notes the ones that were not read before
-- (RecipeCatalog.Settle asks), then applies only-newest to each. A profession the character dropped
-- during the walk has no record. → { prof, stored, pendingBind, ms, steps }.
function ReadJob.Finish(job)
  job.incomplete = job.incomplete or not isIntact(job)
  for professionKey in pairs(job.readKeys) do
    local record = job.db.characters[job.charKey].professions[professionKey]
    if record then
      job.firstRead[professionKey] = record.read ~= true or nil
      record.read = true
      job.anyChanged = applyNewest(job, professionKey) or job.anyChanged
    end
  end
  return { prof = job.key, stored = job.stored, pendingBind = job.pendingBind, ms = job.ms, steps = job.steps }
end

-- The rebuild waits out combat, and until then the present lookup may silence a request for a
-- recipe this job stored: it is dropped at once.
local function rebuild()
  Index.RequestRebuild("read")
  Lookup.Drop()
end

-- A learned recipe that nobody can name puts all professions of the character in doubt. The game may
-- know by now that it belongs to one Craft Alert stores nothing of, such as Cooking.
local function forgetOtherProfessions(job)
  for _, recipeID in ipairs(RecipeCatalog.NamelessLearnt()) do
    local info = job.ops.professionInfo(recipeID)
    RecipeCatalog.ForgetOther(recipeID, info and (info.parentProfessionID or info.professionID))
  end
end

-- Only the window with enchants has texts to fetch. Any other leaves a running fetch alone, since
-- Queue starts over.
function ReadJob.QueueTexts(professionKey)
  if professionKey == RecipeTexts.PROFESSION then
    RecipeTexts.Queue()
  end
end

-- After Finish. The list is saved before the marks are settled, as a name in it can end a doubt; an
-- empty one is not saved, since the game may list nothing yet when the window opens. The lookup is
-- built also when no recipe changed: the first open after the update brings only the list.
function ReadJob.Publish(job)
  if next(job.listed) ~= nil then
    RecipeCatalog.Save(job.key, job.listed, job.listedItems)
  end
  forgetOtherProfessions(job)
  RecipeCatalog.Settle(job)
  ReadJob.QueueTexts(job.key)
  if job.anyChanged then
    rebuild()
  elseif job.incomplete then -- a new doubt: the present lookup must not answer any more
    Lookup.Drop()
  else
    Lookup.Request()
  end
end

-- A read job's onCancel: when the job stored a change, rebuilds the index once with it.
function ReadJob.CancelRebuild(job)
  if job.anyChanged then
    job.anyChanged = false
    rebuild()
  end
end

ns.ReadJob = ReadJob
return ReadJob
