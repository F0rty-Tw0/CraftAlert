local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local Slicer = ns.Slicer or require("CraftAlert.Core.Slicer")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local Lookup = ns.CannotMakeLookup or require("CraftAlert.Model.CannotMakeLookup")
local RecipeCatalog = ns.RecipeCatalog or require("CraftAlert.Professions.RecipeCatalog")

-- Fetches the effect texts of the listed enchants (spec cannot-make §6.2). The first ask for a
-- spell often gives nil and only makes the client load it, so a pass over the missing texts is
-- repeated a few times. Closing the profession window does not stop it. Which recipes need a text
-- is decided by RecipeCatalog.MissingTexts, which is empty where the check is off.
local RecipeTexts = { PROFESSION = Words.ENCHANTING }

local type = type

local JOB = "texts"
-- Seconds from the end of pass n to the start of pass n + 1. After the last pass it stops until
-- the next Queue.
local DELAYS = { 1, 5, 30 }

local timer = nil -- the one pending timer
-- A text was saved since the last lookup request. Kept here and not in the job: a Queue that
-- cancels a running pass must not lose the request for what that pass saved.
local savedSinceRequest = false

local startPass

-- NewTimer and not After: Queue must be able to cancel it. A client without it gets one pass only.
local function scheduleNext(pass)
  local delay = DELAYS[pass]
  local newTimer = _G["C_Timer"].NewTimer
  if delay == nil or type(newTimer) ~= "function" or #RecipeCatalog.MissingTexts() == 0 then
    return
  end
  timer = newTimer(delay, function()
    timer = nil
    -- In an instance the run ends here; leaving it does not start it again.
    if not FlavorCompat.InInstance() then
      startPass(pass + 1)
    end
  end)
end

local function endPass(pass)
  if savedSinceRequest then
    savedSinceRequest = false
    Lookup.Request()
  end
  scheduleNext(pass)
end

local function fetchOne(recipeID)
  FlavorCompat.RequestLoadSpellData(recipeID)
  local text = FlavorCompat.GetSpellDescription(recipeID)
  if Words.IsLoaded(text) and RecipeCatalog.SaveText(recipeID, text) then
    savedSinceRequest = true
  end
end

-- One recipe per step, so the Slicer can stop after each. The IDs are a copy: the saved list may
-- change between two steps.
startPass = function(pass)
  local ids = RecipeCatalog.MissingTexts()
  if #ids == 0 then
    return
  end
  local cursor = 0
  Slicer.Start(JOB, {
    step = function()
      cursor = cursor + 1
      fetchOne(ids[cursor])
      if cursor < #ids then
        return false
      end
      endPass(pass)
      return true
    end,
  })
end

-- After a walk of the Enchanting window, or when the window opens already read. Starts over from
-- the first pass.
function RecipeTexts.Queue()
  if timer then
    timer:Cancel()
    timer = nil
  end
  if not Lookup.IsOn() or FlavorCompat.InInstance() then
    return
  end
  startPass(1)
end

ns.RecipeTexts = RecipeTexts
return RecipeTexts
