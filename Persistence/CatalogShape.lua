local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

-- Shape check for CraftAlertDB.catalog (spec cannot-make §5.3): the recipes the game lists for
-- each profession, also those no character of the player knows.
--   catalog[professionKey] = { build = string, names = { [recipeID] = string }, texts = { [recipeID] = string },
--                              items = { [recipeID] = itemID }? }
-- Schema.Validate calls it at load. Pure data, like Schema. Dropping a bad list is safe: the
-- check can only silence a line with a list, so without one every line alerts.
local CatalogShape = {}

local type = type
local pairs = pairs
local next = next

local LIST_FIELDS = { build = true, names = true, texts = true, items = true }

-- An empty name or text says nothing about a recipe, so it goes like a wrong type.
local function fixRows(rows)
  for recipeID, text in pairs(rows) do
    if type(recipeID) ~= "number" or type(text) ~= "string" or text == "" then
      rows[recipeID] = nil
    end
  end
  return rows
end

local function fixItems(items)
  for recipeID, itemID in pairs(items) do
    if type(recipeID) ~= "number" or type(itemID) ~= "number" or itemID <= 0 then
      items[recipeID] = nil
    end
  end
  return items
end

-- The build says which game version the list is from and the names are the list itself: without
-- either it is useless. The texts are read later than the names, so a list without them is good.
local function isList(list)
  return type(list) == "table" and type(list.build) == "string" and type(list.names) == "table"
end

local function fixList(list, keepUnknown)
  fixRows(list.names)
  list.texts = type(list.texts) == "table" and fixRows(list.texts) or {}
  list.items = type(list.items) == "table" and fixItems(list.items) or nil
  if keepUnknown then
    return
  end
  for field in pairs(list) do
    if not LIST_FIELDS[field] then
      list[field] = nil
    end
  end
end

-- Repairs `catalog` in place and returns it, or nil when it is no table or no list is left.
-- Only Forever saves lists, and its profession keys are skill-line IDs: any other key is wrong.
-- keepUnknown: the save is from a newer version, so fields this one does not know stay.
function CatalogShape.Fix(catalog, keepUnknown)
  if type(catalog) ~= "table" then
    return nil
  end
  for professionKey, list in pairs(catalog) do
    if type(professionKey) == "number" and isList(list) then
      fixList(list, keepUnknown)
    else
      catalog[professionKey] = nil
    end
  end
  return next(catalog) ~= nil and catalog or nil
end

ns.CatalogShape = CatalogShape
return CatalogShape
