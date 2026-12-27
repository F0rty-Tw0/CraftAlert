local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")

-- The Forever merge of "First Last-Realm" keys into "First Last" (Persistence/ForeverKeys).
local BS, TAILOR = 164, 197
local REALM = "OldRealm"

-- Fresh modules on `flavor`; the player is First Last and the client names `realm` (nil: none).
local function load(flavor, realm)
  Wow.reset()
  Wow.flavor(flavor)
  Wow.stub("UnitName", function()
    return "First", "Last"
  end)
  Wow.stub("GetNormalizedRealmName", function()
    return realm or ""
  end)
  Wow.stub("GetRealmName", function()
    return realm or ""
  end)
  Fresh.require("Core.FlavorCompat")
  Fresh.require("Core.PlayerName").Init()
  Fresh.require("Core.Constants")
  Fresh.require("Persistence.Defaults")
  return Fresh.require("Persistence.ForeverKeys"), Fresh.require("Persistence.Schema")
end

local function copy(value)
  if type(value) ~= "table" then
    return value
  end
  local result = {}
  for key, inner in pairs(value) do
    result[key] = copy(inner)
  end
  return result
end

local function profession(name, primary, read, newestLine)
  return { name = name, primary = primary, read = read, newestLine = newestLine }
end

local function character(fields)
  local record = { source = "local", enabled = true, realms = {}, professions = {}, recipes = {} }
  for key, value in pairs(fields or {}) do
    record[key] = value
  end
  return record
end

-- The played character saved twice, an alt under its realm key only, and one lead of each kind.
local function twinDb()
  return {
    characters = {
      ["First Last"] = character({
        professions = { [BS] = profession("Blacksmithing", false, false) },
        recipes = { [1] = { name = "Belt", prof = BS, item = 11 }, [2] = { name = "Helm", prof = BS, muted = true } },
      }),
      ["First Last-OldRealm"] = character({
        class = "WARRIOR",
        professions = { [BS] = profession("Blacksmithing", true, true, 2872), [TAILOR] = profession("Tailoring", false, true) },
        recipes = {
          [1] = { name = "Old Belt", prof = BS, muted = true },
          [2] = { name = "Helm", prof = BS },
          [3] = { name = "Robe", prof = TAILOR },
        },
      }),
      ["Alt Name-OldRealm"] = character({ enabled = false, recipes = { [4] = { name = "Bag", prof = TAILOR, muted = true } } }),
    },
    leads = {
      { id = 1, customer = "Some Buyer-OldRealm", crafter = "First Last-OldRealm", time = 5, greeted = true },
      { id = 2, customer = "Some Buyer", crafter = "First Last", time = 6 },
    },
    recentGreeted = { ["Some Buyer-OldRealm"] = 90, ["Some Buyer"] = 40, ["Other Buyer-OldRealm"] = 7 },
  }
end

local MERGED = {
  characters = {
    ["First Last"] = character({
      class = "WARRIOR",
      professions = { [BS] = profession("Blacksmithing", true, true, 2872), [TAILOR] = profession("Tailoring", false, true) },
      recipes = {
        [1] = { name = "Belt", prof = BS, item = 11, muted = true },
        [2] = { name = "Helm", prof = BS, muted = true },
        [3] = { name = "Robe", prof = TAILOR },
      },
    }),
    ["Alt Name"] = character({ enabled = false, recipes = { [4] = { name = "Bag", prof = TAILOR, muted = true } } }),
  },
  leads = {
    { id = 1, customer = "Some Buyer", crafter = "First Last", time = 5, greeted = true },
    { id = 2, customer = "Some Buyer", crafter = "First Last", time = 6 },
  },
  recentGreeted = { ["Some Buyer"] = 90, ["Other Buyer"] = 7 },
}

-- Nothing the player chose is lost, and a second run, with or without a realm, changes nothing.
local function testMergesTwins()
  for _, realm in ipairs({ false, REALM }) do
    local ForeverKeys = load("forever", realm or nil)
    local db = twinDb()
    ForeverKeys.Merge(db)
    Assert.same(db, MERGED)
    ForeverKeys.Merge(db)
    Assert.same(db, MERGED)
  end
  local ForeverKeys = load("forever", "ThirdRealm")
  local db = copy(MERGED)
  ForeverKeys.Merge(db)
  Assert.same(db, MERGED, "a client naming another realm switches nothing off")
end

-- An older version wrote one realm key into a merged db: only that record is folded in.
local function testHalfMerged()
  local ForeverKeys = load("forever", nil)
  local db = copy(MERGED)
  db.characters["First Last-OldRealm"] = character({ recipes = { [5] = { name = "Boots", prof = BS } } })
  db.leads[2].crafter = "First Last-OldRealm"
  ForeverKeys.Merge(db)
  local expected = copy(MERGED)
  expected.characters["First Last"].recipes[5] = { name = "Boots", prof = BS }
  Assert.same(db, expected)
end

local function testOtherFlavorsUntouched()
  for _, flavor in ipairs({ "retail", "era", "tbc", "wrath", "cata", "mop" }) do
    local ForeverKeys = load(flavor, REALM)
    local db = twinDb()
    local characters = db.characters
    ForeverKeys.Merge(db)
    Assert.same(db, twinDb(), flavor)
    Assert.equal(db.characters, characters, flavor)
  end
end

-- An alt of another realm was not listened for while the client named the player's. Its key loses
-- the realm that held it back, so it is switched off; a linked one, one of the same realm and the
-- played character itself stay on.
local function testOtherRealmAltStaysQuiet()
  local function alts()
    return {
      characters = {
        ["First Last-Beta"] = character(),
        ["Far Alt-Beta"] = character(),
        ["Linked Alt-Beta"] = character({ linkedRealms = { REALM } }),
        ["Near Alt-OldRealm"] = character(),
        ["Both Alt-Beta"] = character(),
        ["Both Alt-OldRealm"] = character(),
      },
      leads = {},
      recentGreeted = {},
    }
  end
  local ForeverKeys = load("forever", REALM)
  local db = alts()
  ForeverKeys.Merge(db)
  local enabled = {}
  for key, record in pairs(db.characters) do
    enabled[key] = record.enabled
  end
  Assert.same(enabled, { ["First Last"] = true, ["Far Alt"] = false, ["Linked Alt"] = true, ["Near Alt"] = true, ["Both Alt"] = true })

  -- No realm named: the older version listened for them all, so nothing changes.
  ForeverKeys = load("forever", nil)
  db = alts()
  ForeverKeys.Merge(db)
  Assert.equal(db.characters["Far Alt"].enabled, true)
end

-- One local record makes the character this account's own.
local function testSource()
  local ForeverKeys = load("forever", nil)
  local db = {
    characters = {
      ["Own Alt"] = character({ source = "import", importedAt = 9 }),
      ["Own Alt-OldRealm"] = character(),
      ["Their Alt-A"] = character({ source = "import", importedAt = 9 }),
      ["Their Alt-B"] = character({ source = "import", importedAt = 8 }),
    },
    leads = {},
    recentGreeted = {},
  }
  ForeverKeys.Merge(db)
  Assert.same(db.characters, { ["Own Alt"] = character(), ["Their Alt"] = character({ source = "import", importedAt = 9 }) })
end

-- Whatever the load's Schema check lets through merges without raising, and a key without a name
-- keeps its record. A db the merge cannot read is left as it was.
local function testOddValues()
  local ForeverKeys, Schema = load("forever", nil)
  local db = Schema.Validate({
    characters = {
      ["-Realm"] = { recipes = { [1] = { name = "Kept", prof = BS } } },
      ["Name-"] = { professions = "junk", recipes = { [1] = { name = "A", prof = BS }, [2] = 5 } },
      ["Name--x-y"] = { enabled = "yes", linkedRealms = 7, recipes = { x = { name = "B", prof = "bs", muted = "no" } } },
      [7] = {},
      Gone = "junk",
    },
    leads = { { customer = "-", crafter = "-R", time = 1 }, "junk" },
    recentGreeted = { ["-R"] = 1, ["A-"] = 2, [3] = 4, B = "x" },
  })
  ForeverKeys.Merge(db)
  Assert.equal(db.characters["-Realm"].recipes[1].name, "Kept")
  Assert.same(db.characters.Name.recipes, { [1] = { name = "A", prof = BS }, x = { name = "B", prof = "bs" } })
  Assert.same(db.recentGreeted, { ["-R"] = 1, A = 2 })
  Assert.equal(db.leads[1].crafter, "-R")

  ---@type table
  local broken = twinDb()
  broken.leads[2] = 5
  local before = copy(broken)
  Assert.falsy(pcall(ForeverKeys.Merge, broken))
  Assert.same(broken, before, "nothing is written when the merge raises")
end

return function()
  testMergesTwins()
  testHalfMerged()
  testOtherFlavorsUntouched()
  testOtherRealmAltStaysQuiet()
  testSource()
  testOddValues()
  Wow.reset()
end
