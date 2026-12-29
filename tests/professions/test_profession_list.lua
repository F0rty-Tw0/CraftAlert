local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local ProfessionsRetail = require("tests.helpers.professions_retail")

local BS, ENCH, MINING, COOKING, FIRST_AID = 164, 333, 186, 185, 129
local CHAR = "Crafter-OwnRealm"

local function load(flavor)
  Wow.reset()
  if flavor then
    Wow.flavor(flavor)
  end
  Fresh.require("Core.FlavorCompat")
  Fresh.require("Model.ProfessionWords")
  return Fresh.require("Professions.ProfessionList"), Fresh.require("Persistence.Defaults")
end

local function slot(name, skillLine)
  return { name = name, skillLine = skillLine }
end

-- A full list saves the player's class token; no UnitClass, a secret class or a partial list leaves it unset.
local function testSavesClass()
  local ProfessionList, Defaults = load()
  local db = Defaults.Db()
  ProfessionsRetail.install({ slots = { slot("Enchanting", ENCH) } })
  ProfessionList.Refresh(db, CHAR)
  Assert.equal(db.characters[CHAR].class, nil, "no UnitClass")

  Wow.stub("UnitClass", function()
    return "Mage", "MAGE"
  end)
  ProfessionList.Refresh(db, CHAR)
  Assert.equal(db.characters[CHAR].class, "MAGE")

  ProfessionList, Defaults = load()
  db = Defaults.Db()
  Wow.stub("UnitClass", function()
    return "Mage", "MAGE"
  end)
  -- In game a secret token is still a string, so only the secret test can stop it.
  local FlavorCompat = require("CraftAlert.Core.FlavorCompat")
  local realSecret = FlavorCompat.issecretvalue
  FlavorCompat.issecretvalue = function(value)
    return value == "MAGE" or realSecret(value)
  end
  ProfessionsRetail.install({ slots = { slot("Enchanting", ENCH) } })
  ProfessionList.Refresh(db, CHAR)
  FlavorCompat.issecretvalue = realSecret
  Assert.equal(db.characters[CHAR].class, nil, "secret class")

  ProfessionList, Defaults = load()
  db = Defaults.Db()
  Wow.stub("UnitClass", function()
    return "Mage", "MAGE"
  end)
  ProfessionsRetail.install({ slots = { false, false, slot("Cooking", COOKING) } })
  ProfessionList.Refresh(db, CHAR)
  Assert.equal(db.characters[CHAR], nil, "a partial list creates nothing")
end

-- The played character is this account's own: a record stored from an import string stops being an
-- import at login, on a partial read too, so it is exported and a later import skips it.
local function testPlayedImportBecomesLocal()
  local professions = { [BS] = { name = "Blacksmithing", primary = false, read = true } }
  for _, slots in ipairs({ { slot("Blacksmithing", BS) }, { false, false, slot("Cooking", COOKING) } }) do
    local ProfessionList, Defaults = load()
    local db = Defaults.Db()
    local alt = { source = "import", importedAt = 5, enabled = true, realms = {}, professions = {}, recipes = {} }
    db.characters[CHAR] = { source = "import", importedAt = 5, enabled = true, realms = {}, professions = professions, recipes = {} }
    db.characters["Alt-OwnRealm"] = alt
    ProfessionsRetail.install({ slots = slots })
    ProfessionList.Refresh(db, CHAR)
    Assert.equal(db.characters[CHAR].source, "local")
    Assert.equal(db.characters[CHAR].importedAt, nil)
    Assert.equal(alt.source, "import", "another character keeps its source")
    local ExportString = Fresh.require("Persistence.ExportString")
    local data = assert(ExportString.Decode(ExportString.Encode(db, "retail"), "retail"))
    Assert.same(ExportString.Apply(db, data), { characters = 0, recipes = 0, skipped = 1 })
  end
end

-- Spec cannot-make §5.2 case 2: a local list never expires, so a record that stops being an import
-- leaves its professions in doubt, once. Forever only.
local function testPlayedImportIsInDoubt()
  local both = { slot("Blacksmithing", BS), slot("Enchanting", ENCH) }
  local partial = { false, false, slot("Cooking", COOKING) }
  local function record(source)
    local professions = { [BS] = { name = "Blacksmithing", primary = false, read = true } }
    return { source = source, importedAt = 5, enabled = true, realms = {}, professions = professions, recipes = {} }
  end
  for _, case in ipairs({ { "forever", "import", true }, { "forever", "local", nil }, { "retail", "import", nil } }) do
    local flavor, source, unsure = case[1], case[2], case[3]
    local label = flavor .. " " .. source
    local ProfessionList, Defaults = load(flavor)
    local db = Defaults.Db()
    db.characters[CHAR] = record(source)
    db.characters["Alt"] = record("import")
    local state = ProfessionsRetail.install({ slots = partial })
    ProfessionList.Refresh(db, CHAR)
    Assert.equal(db.characters[CHAR].professions[BS].unsure, unsure, label .. ", a partial read")
    state.slots = both
    ProfessionList.Refresh(db, CHAR)
    Assert.equal(db.characters[CHAR].professions[BS].unsure, unsure, label .. ", kept by the full read")
    Assert.equal(db.characters[CHAR].professions[ENCH].unsure, nil, label .. ", a new profession is unread, not unsure")
    Assert.equal(db.characters["Alt"].professions[BS].unsure, nil, label .. ", another character")
    db.characters[CHAR].professions[BS].unsure = nil -- its window was walked
    ProfessionList.Refresh(db, CHAR)
    Assert.equal(db.characters[CHAR].professions[BS].unsure, nil, label .. ", set once")

    db.characters[CHAR] = record(source)
    ProfessionList.Refresh(db, CHAR)
    Assert.equal(db.characters[CHAR].professions[BS].unsure, unsure, label .. ", a full read")
  end
end

return function()
  testSavesClass()
  testPlayedImportBecomesLocal()
  testPlayedImportIsInDoubt()
  for _, flavor in ipairs({ "retail", "forever" }) do
    local ProfessionList, Defaults = load(flavor)
    local db = Defaults.Db()

    -- Blacksmithing + Mining fill the profession slots; Cooking and First Aid (Forever) are secondary.
    ProfessionsRetail.install({
      slots = { slot("Blacksmithing", BS), slot("Mining", MINING), slot("First Aid", FIRST_AID), false, slot("Cooking", COOKING) },
    })
    ProfessionList.Refresh(db, CHAR)

    local character = db.characters[CHAR]
    Assert.same(character.professions, { [BS] = { name = "Blacksmithing", primary = false, read = false } }, flavor)
    Assert.equal(character.source, "local")
    Assert.equal(character.enabled, true)
    Assert.same(ProfessionList.Order(), { BS })
    Assert.truthy(ProfessionList.IsStored(db, CHAR, BS))
    Assert.falsy(ProfessionList.IsStored(db, CHAR, COOKING))
    Assert.falsy(ProfessionList.IsStored(db, CHAR, MINING))
    Assert.falsy(ProfessionList.IsStored(db, "Nobody-Realm", BS))
    Assert.same(ProfessionList.UnreadNames(db, CHAR), { "Blacksmithing" })
  end

  local ProfessionList, Defaults = load()
  local db = Defaults.Db()
  local state = ProfessionsRetail.install({ slots = { slot("Enchanting", ENCH), slot("Blacksmithing", BS) } })

  -- Slot order is the tie-break order. `primary` is the player's choice, never the slot.
  ProfessionList.Refresh(db, CHAR)
  Assert.same(ProfessionList.Order(), { ENCH, BS })
  Assert.equal(db.characters[CHAR].professions[BS].primary, false)
  Assert.equal(db.characters[CHAR].professions[ENCH].primary, false)
  Assert.same(ProfessionList.UnreadNames(db, CHAR), { "Blacksmithing", "Enchanting" })

  -- A refresh keeps the read flag, the recipes and what the player muted.
  local professions = db.characters[CHAR].professions
  professions[BS].read = true
  professions[BS].primary = true
  professions[BS].newestLine = 2883
  db.characters[CHAR].recipes[1] = { name = "belt", prof = BS, muted = true }
  db.characters[CHAR].recipes[2] = { name = "enchant bracer", prof = ENCH }
  ProfessionList.Refresh(db, CHAR)
  Assert.equal(db.characters[CHAR].professions[BS].read, true)
  Assert.equal(db.characters[CHAR].professions[BS].primary, true, "a chosen primary survives a refresh")
  Assert.equal(db.characters[CHAR].professions[ENCH].primary, false)
  Assert.equal(db.characters[CHAR].professions[BS].newestLine, 2883, "a refresh keeps newestLine")
  Assert.equal(db.characters[CHAR].professions[ENCH].newestLine, nil, "and adds none")
  Assert.equal(db.characters[CHAR].recipes[1].muted, true)
  Assert.same(ProfessionList.UnreadNames(db, CHAR), { "Enchanting" })

  -- A dropped profession leaves with its recipes; other characters are untouched.
  db.characters["Alt-OwnRealm"] = {
    source = "local",
    enabled = true,
    realms = {},
    professions = { [BS] = { name = "Blacksmithing", primary = true, read = true } },
    recipes = { [1] = { name = "belt", prof = BS } },
  }
  state.slots = { slot("Enchanting", ENCH) }
  ProfessionList.Refresh(db, CHAR)
  Assert.falsy(ProfessionList.IsStored(db, CHAR, BS))
  Assert.equal(db.characters[CHAR].recipes[1], nil)
  Assert.truthy(db.characters[CHAR].recipes[2])
  Assert.truthy(db.characters["Alt-OwnRealm"].recipes[1])
  Assert.truthy(ProfessionList.IsStored(db, "Alt-OwnRealm", BS))
  Assert.same(ProfessionList.Order(), { ENCH })

  -- An alt's own refresh keeps its choice: primary = false stays false.
  db.characters["Alt-OwnRealm"].professions[BS].primary = false
  state.slots = { slot("Blacksmithing", BS) }
  ProfessionList.Refresh(db, "Alt-OwnRealm")
  Assert.equal(db.characters["Alt-OwnRealm"].professions[BS].primary, false)

  -- No profession API (or no crafting profession on a new character): nothing is written.
  local empty = Defaults.Db()
  Wow.stub("GetProfessions", nil)
  ProfessionList.Refresh(empty, CHAR)
  Assert.equal(empty.characters[CHAR], nil)
  ProfessionsRetail.install({ slots = { slot("Mining", MINING) } })
  ProfessionList.Refresh(empty, CHAR)
  Assert.equal(empty.characters[CHAR], nil)

  -- ...and a stored character keeps everything when the API is missing.
  Wow.stub("GetProfessions", nil)
  ProfessionList.Refresh(db, CHAR)
  Assert.truthy(db.characters[CHAR].recipes[2])

  -- Unknown data never deletes: no slot at all, or a slot whose skill line has not loaded.
  state = ProfessionsRetail.install({ slots = { slot("Enchanting", ENCH) } })
  ProfessionList.Refresh(db, CHAR)
  state.slots = {}
  ProfessionList.Refresh(db, CHAR)
  Assert.truthy(ProfessionList.IsStored(db, CHAR, ENCH))
  Assert.truthy(db.characters[CHAR].recipes[2])
  state.slots = { slot("Enchanting", nil) }
  ProfessionList.Refresh(db, CHAR)
  Assert.truthy(ProfessionList.IsStored(db, CHAR, ENCH))
  Assert.truthy(db.characters[CHAR].recipes[2])
  Assert.same(ProfessionList.Order(), { ENCH })

  -- At login the secondary slots may load before the profession slots: with both profession
  -- slots empty, a character with professions stored keeps them (a partial read).
  state.slots = { false, false, slot("Cooking", COOKING) }
  Assert.equal(ProfessionList.Refresh(db, CHAR), false)
  Assert.truthy(ProfessionList.IsStored(db, CHAR, ENCH))
  Assert.truthy(db.characters[CHAR].recipes[2])
  Assert.same(ProfessionList.Order(), { ENCH })

  -- A list of non-crafting professions only is real data: the crafting professions drop.
  state.slots = { slot("Mining", MINING) }
  ProfessionList.Refresh(db, CHAR)
  Assert.same(db.characters[CHAR].professions, {})
  Assert.same(db.characters[CHAR].recipes, {})
  Assert.same(ProfessionList.Order(), {})

  -- Unknown data at login (the first Refresh of a session) seeds the order from the stored
  -- professions, sorted; once the data is known (SKILL_LINES_CHANGED), Refresh says whether the
  -- order it set differs, so the index can be rebuilt.
  ProfessionList, Defaults = load()
  db = Defaults.Db()
  db.characters[CHAR] = {
    source = "local",
    enabled = true,
    realms = {},
    professions = {
      [ENCH] = { name = "Enchanting", primary = false, read = true },
      [BS] = { name = "Blacksmithing", primary = false, read = true },
    },
    recipes = { [1] = { name = "belt", prof = BS }, [2] = { name = "enchant bracer", prof = ENCH } },
  }
  state = ProfessionsRetail.install({ slots = { false, false, slot("Cooking", COOKING) } })
  Assert.equal(ProfessionList.Refresh(db, CHAR), false)
  Assert.same(ProfessionList.Order(), { BS, ENCH })
  Assert.same(db.characters[CHAR].recipes[1], { name = "belt", prof = BS })
  state.slots = { slot("Enchanting", ENCH), slot("Blacksmithing", BS), slot("Cooking", COOKING) }
  Assert.equal(ProfessionList.Refresh(db, CHAR), true)
  Assert.same(ProfessionList.Order(), { ENCH, BS })
  Assert.equal(ProfessionList.Refresh(db, CHAR), false, "the same list again changes nothing")
  -- A later partial read keeps the order the full read set.
  state.slots = { false, false, slot("Cooking", COOKING) }
  Assert.equal(ProfessionList.Refresh(db, CHAR), false)
  Assert.same(ProfessionList.Order(), { ENCH, BS })
  ProfessionList = load() -- Wow.reset drops the profession API stubs
  ProfessionList.Refresh(db, CHAR)
  Assert.same(ProfessionList.Order(), { BS, ENCH }, "a missing API seeds the order too")

  -- A hand-edited db can mix key types (the Schema keeps number and string keys): the seed takes
  -- the skill-line IDs this flavor writes and leaves the rest out, without raising.
  ProfessionList = load()
  db.characters[CHAR].professions[tostring(ENCH)] = { name = "Enchanting", primary = false, read = true }
  db.characters[CHAR].professions.Tailoring = { name = "Tailoring", primary = false, read = true }
  ProfessionsRetail.install({ slots = { false, false, slot("Cooking", COOKING) } })
  Assert.equal(ProfessionList.Refresh(db, CHAR), false)
  Assert.same(ProfessionList.Order(), { BS, ENCH }, "string keys are left out of the seed")
end
