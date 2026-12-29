local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local PlayerName = ns.PlayerName or require("CraftAlert.Core.PlayerName")
local TableKit = ns.TableKit or require("CraftAlert.Core.TableKit")

-- Forever only: older versions stored a character as "First Last-Realm" while the client named a
-- realm and as "First Last" once it stopped, so one character could be saved twice and the older
-- copy went on alerting as an alt. The key there is now the name alone (PlayerName), and Merge
-- brings a stored db to it: the character records, each lead's customer and crafter, and
-- recentGreeted. Only the silenced lines hold names too, and they never had a realm key.
local ForeverKeys = {}

local CopyMap = TableKit.CopyMap
local ipairs = ipairs
local match = string.match
local max, min = math.max, math.min
local pairs = pairs

-- A key without a usable name ("-Realm") stays as it is: its record is kept, not guessed at.
local function nameKey(key)
  return PlayerName.Normalize(key) or key
end

local function holds(list, realm)
  for _, stored in ipairs(list or {}) do
    if stored == realm then
      return true
    end
  end
  return false
end

-- Whether the older versions listened for this record while the client names `clientRealm`: every
-- record when it names none, else those of that realm or linked to it. The played character always
-- counts, whatever realm its older key names.
local function wasInScope(key, record, clientRealm)
  local realm = match(key, "%-(.+)$")
  if clientRealm == nil or realm == nil or realm == clientRealm or nameKey(key) == PlayerName.Own() then
    return true
  end
  return holds(record.linkedRealms, clientRealm) or holds(record.realms, clientRealm)
end

-- A copy that foldInto may change: the record, its profession entries and its recipe map.
local function copyRecord(record)
  local copy = CopyMap(record)
  copy.professions, copy.recipes = {}, CopyMap(record.recipes)
  for key, profession in pairs(record.professions) do
    copy.professions[key] = CopyMap(profession)
  end
  return copy
end

local function fillMissing(into, from)
  for key, value in pairs(from) do
    if into[key] == nil then
      into[key] = value
    end
  end
end

-- Spec cannot-make §5.2 case 2: the joined record is local, and a local list never expires. So each
-- profession the import brings is in doubt, unless the local record's own window of it was read.
-- Either record can be the import; two of a kind set no mark.
local function markImported(into, from)
  if (into.source == "import") == (from.source == "import") then
    return
  end
  local own, import = into, from
  if into.source == "import" then
    own, import = from, into
  end
  for key, profession in pairs(import.professions) do
    local mine = own.professions[key]
    if not (mine and mine.read == true) then
      profession.unsure = true
    end
  end
end

-- → the `importedAt` of the joined record. The recipes of two imports are as old as the older one,
-- and of unknown age when either has no date or one in the future: the other's fresh date must not
-- stand for them. A local record has none: it is no copy that ages.
local function joinedImportedAt(into, from)
  local first, second = into.importedAt, from.importedAt
  if into.source == "local" or from.source == "local" or first == nil or second == nil then
    return nil
  end
  if max(first, second) > _G["time"]() then
    return nil
  end
  return min(first, second)
end

-- Adds a second record of the same character to `into`, whose own values win. The player's choices
-- (a mute, a main crafter) and the doubt marks hold when either record has them; mergedCharacters
-- sets `enabled`. The marks and the date of an import are worked out first: the join below changes
-- `read`, `source` and `importedAt`.
local function foldInto(into, from)
  markImported(into, from)
  local importedAt = joinedImportedAt(into, from)
  for key, profession in pairs(from.professions) do
    local mine = into.professions[key]
    if mine then
      mine.primary = mine.primary or profession.primary
      mine.read = mine.read or profession.read
      mine.unsure = mine.unsure or profession.unsure
      fillMissing(mine, profession)
    end
  end
  for key, recipe in pairs(from.recipes) do
    local mine = into.recipes[key]
    if mine and recipe.muted and not mine.muted then
      mine = CopyMap(mine)
      mine.muted = true
      into.recipes[key] = mine
    end
  end
  fillMissing(into.professions, from.professions)
  fillMissing(into.recipes, from.recipes)
  if into.learnt and from.learnt then
    -- A new table: copyRecord shares the stored one, which stays as it was if the merge raises.
    into.learnt = CopyMap(into.learnt)
    fillMissing(into.learnt, from.learnt)
  end
  if from.source == "local" then
    into.source = "local"
  end
  fillMissing(into, from)
  into.importedAt = importedAt
end

-- Sorted, so a key without a realm, the newest record, comes before its "-Realm" copies and wins.
-- It stays on when a record that was listened for is on: a player may have unticked only the older
-- copy, to be rid of it. A character only other-realm records name was not listened for: with the
-- realm gone nothing would hold it back, so it is switched off (the Crafters page turns it on).
local function mergedCharacters(characters)
  local clientRealm = PlayerName.ClientRealm()
  local merged, listening = {}, {}
  for _, key in ipairs(TableKit.SortedKeys(characters)) do
    local name, record = nameKey(key), copyRecord(characters[key])
    listening[name] = listening[name] or (record.enabled ~= false and wasInScope(key, record, clientRealm))
    if merged[name] then
      foldInto(merged[name], record)
    else
      merged[name] = record
    end
  end
  for name, record in pairs(merged) do
    record.enabled = listening[name]
  end
  return merged
end

local function renamedLeads(leads)
  local renamed = {}
  for i, lead in ipairs(leads) do
    local copy = CopyMap(lead)
    copy.customer, copy.crafter = nameKey(lead.customer), nameKey(lead.crafter)
    renamed[i] = copy
  end
  return renamed
end

-- The newer greeting of a customer stored under two keys counts.
local function renamedGreeted(recentGreeted)
  local renamed = {}
  for key, greetedAt in pairs(recentGreeted) do
    local name = nameKey(key)
    renamed[name] = max(greetedAt, renamed[name] or greetedAt)
  end
  return renamed
end

-- Call at PLAYER_LOGIN, after PlayerName.Init and before anything holds one of the db's tables. A
-- db without realm keys comes out equal, so it runs at every login (an older version may have
-- written realm keys again). All three tables are built first and stored last: if this raises, the
-- db is as it was.
function ForeverKeys.Merge(db)
  if not FlavorCompat.isForever then
    return
  end
  local characters, leads, recentGreeted = mergedCharacters(db.characters), renamedLeads(db.leads), renamedGreeted(db.recentGreeted)
  db.characters, db.leads, db.recentGreeted = characters, leads, recentGreeted
end

ns.ForeverKeys = ForeverKeys
return ForeverKeys
