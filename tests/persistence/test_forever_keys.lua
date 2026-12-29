local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")
local Fixture = require("tests.helpers.matcher_fixture")
local Book = require("tests.helpers.cannot_make_fixture")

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

-- Players unticked the older copy to be rid of it: the joined character stays on while a record that
-- was listened for is on, at every login. Off in all of those is the player's choice.
local function testOneCopySwitchedOff()
  local function off()
    return character({ enabled = false })
  end
  -- { what, realm the client names, characters, name, enabled after it }
  local cases = {
    { "the older copy is off", false, { ["First Last"] = character(), ["First Last-OldRealm"] = off() }, "First Last", true },
    { "the newer copy is off", REALM, { ["First Last"] = off(), ["First Last-OldRealm"] = character() }, "First Last", true },
    { "both are off", false, { ["First Last"] = off(), ["First Last-OldRealm"] = off() }, "First Last", false },
    { "the copy that is on was out of scope", REALM, { ["Alt Name-Beta"] = character(), ["Alt Name-OldRealm"] = off() }, "Alt Name", false },
  }
  for _, case in ipairs(cases) do
    local ForeverKeys = load("forever", case[2] or nil)
    local db = { characters = case[3], leads = {}, recentGreeted = {} }
    for _, run in ipairs({ "merge", "second merge" }) do
      ForeverKeys.Merge(db)
      Assert.equal(db.characters[case[4]].enabled, case[5], case[1] .. ", " .. run)
    end
  end
end

-- One local record makes the character this account's own.
local function testSource()
  local ForeverKeys = load("forever", nil)
  Wow.clock.time = 9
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
  Assert.same(db.characters, { ["Own Alt"] = character(), ["Their Alt"] = character({ source = "import", importedAt = 8 }) })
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

-- Spec cannot-make §5.2 case 2 and §5.3: the doubt marks of two records of one character, and the age
-- of what they join to: a fresh date must not make the recipes of an older import count as fresh.
local function testMarks()
  local function pair(first, second)
    return { characters = { ["First Last"] = first, ["First Last-OldRealm"] = second }, leads = {}, recentGreeted = {} }
  end
  local function smith(source, read, unsure, importedAt)
    local record = profession("Blacksmithing", false, read)
    record.unsure = unsure
    return character({ source = source, importedAt = importedAt, professions = { [BS] = record } })
  end
  -- { what, first record, second record, unsure after it, importedAt after it }
  local cases = {
    { "import into an unread local", smith("local", false), smith("import", true), true },
    { "import into a read local", smith("local", true), smith("import", true, nil, 9), nil },
    { "import into a local without the profession", character(), smith("import", true), true },
    { "the import has the bare key", smith("import", true), smith("local", false), true },
    { "the import has the bare key, the local one was read", smith("import", true), smith("local", true), nil },
    { "the profession is the local record's alone", smith("local", true), character({ source = "import" }), nil },
    { "two imports, the second is older", smith("import", true, nil, 9), smith("import", true, nil, 8), nil, 8 },
    { "two imports, the first is older", smith("import", true, nil, 8), smith("import", true, nil, 9), nil, 8 },
    { "two imports, the first has no date", smith("import", true), smith("import", true, nil, 8), nil, nil },
    { "two imports, the second has no date", smith("import", true, nil, 8), smith("import", true), nil, nil },
    { "two imports, the first is dated in the future", smith("import", true, nil, 11), smith("import", true, nil, 8), nil, nil },
    { "two imports, the second is dated in the future", smith("import", true, nil, 8), smith("import", true, nil, 11), nil, nil },
    { "two imports, one is dated now", smith("import", true, nil, 10), smith("import", true, nil, 8), nil, 8 },
    { "the first record is in doubt", smith("local", true, true), smith("local", true), true },
    { "the second record is in doubt", smith("local", true, false), smith("local", true, true), true },
  }
  for _, case in ipairs(cases) do
    local ForeverKeys = load("forever", nil)
    Wow.clock.time = 10
    local db = pair(case[2], case[3])
    for _, run in ipairs({ "merge", "second merge" }) do
      ForeverKeys.Merge(db)
      local merged = db.characters["First Last"]
      Assert.equal(merged.professions[BS].unsure, case[4], case[1] .. ", " .. run)
      Assert.equal(merged.importedAt, case[5], case[1] .. ", " .. run)
    end
  end

  local ForeverKeys = load("forever", nil)
  local mine, other = { [5] = true }, { [6] = true }
  local db = pair(character({ learnt = mine }), character({ learnt = other }))
  ForeverKeys.Merge(db)
  Assert.same(db.characters["First Last"].learnt, { [5] = true, [6] = true })
  Assert.same({ mine, other }, { { [5] = true }, { [6] = true } }, "the stored maps are not edited: a merge that raises leaves the db as it was")
  db = pair(character(), character({ learnt = other }))
  ForeverKeys.Merge(db)
  Assert.same(db.characters["First Last"].learnt, { [6] = true })
end

-- The same in chat: the import with the enchanting recipe decides how old the joined list is.
local function testJoinedImportsInChat()
  local DAY = 86400
  local function answer(age)
    local ns, db = Book.load()
    Wow.clock.time = Book.NOW
    local function import(seconds, recipes)
      local record = Fixture.character({ Fixture.ENCH }, recipes)
      record.source, record.importedAt = "import", Book.NOW - seconds
      return record
    end
    db.characters = {
      ["X-A"] = import(60, {}),
      ["X-B"] = import(age, { [1] = { name = "Enchant Boots - Speed", prof = Fixture.ENCH } }),
    }
    Fresh.require("Persistence.ForeverKeys").Merge(db)
    Assert.equal(db.characters.X.enabled, true)
    Book.start(ns, db)
    return Book.answer(ns, "lf enchanter crusader")
  end
  Assert.equal(answer(DAY), "S", "both are fresh")
  Assert.equal(answer(30 * DAY), "A")
  Assert.equal(answer(-DAY), "A", "a date in the future says nothing about the age")
end

return function()
  testMergesTwins()
  testHalfMerged()
  testOtherFlavorsUntouched()
  testOtherRealmAltStaysQuiet()
  testOneCopySwitchedOff()
  testSource()
  testOddValues()
  testMarks()
  testJoinedImportsInChat()
  Wow.reset()
end
