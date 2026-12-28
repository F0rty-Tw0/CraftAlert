local Assert = require("tests.helpers.assert")
local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "WTB Lionheart Helm" asks for one item nobody here makes, so its "helm" is no request for the tailor's
-- helms (user report 2026-12-28; ItemNames).
local BS, ENCH, TAILOR = Fixture.BS, Fixture.ENCH, Fixture.TAILOR
local GEAR = "profession:" .. TAILOR
local WARRIOR, MAGE = "Player-1-W", "Player-1-M"

-- Item stubs of the tailor's pieces, two per slot, so a slot word alone is a lead for the profession.
local LOCS = { "INVTYPE_HEAD", "INVTYPE_FEET", "INVTYPE_HAND", "INVTYPE_LEGS", "INVTYPE_ROBE", "INVTYPE_CLOAK", "INVTYPE_WAIST" }

local function openIndex(flavor, extra)
  local ns = Fixture.load(flavor)
  local recipes = {}
  for i, loc in ipairs(LOCS) do
    for n = 1, 2 do
      local id = 6000 + i * 2 + n
      Fixture.items[id] = { loc, 4, 1 }
      recipes[id] = { item = id, name = "Woven Thing " .. id, prof = TAILOR }
    end
  end
  for id = 6051, 6052 do
    Fixture.items[id] = { "INVTYPE_BAG", 1, 0 }
    recipes[id] = { item = id, name = "Woven Sack " .. id, prof = TAILOR }
  end
  Fixture.stubItems()
  local db = ns.Defaults.Db()
  db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, recipes)
  db.characters["Ench-Realm"] = Fixture.character({ ENCH }, { [1] = { name = "Enchant Gloves - Agility", prof = ENCH } })
  if extra then
    extra(db)
  end
  ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  Fixture.stubClasses({ [WARRIOR] = "WARRIOR", [MAGE] = "MAGE" })
  return ns
end

local function expectAll(ns, outcome, lines, guid)
  for _, line in ipairs(lines) do
    Fixture.expect(ns, line, outcome, nil, guid)
  end
end

local FOREIGN = {
  "WTB Lionheart Helm",
  "WTB Justice Greaves",
  "WTB BLACK DRAGONSCALE HELM",
  "LF Crafter Lionheart Helm",
  "LF someone to make lionheart helm",
  "LF helm of valor",
  "LF gloves of the magister",
  "LF magister's boots",
  "LF devilsaur leggings",
  "LF ornate mithril boots",
  "LF stormrage cloak",
  "need lionheart helm, back in 5",
  "need lionheart helm back in 5",
  "WTB lionheart helm and justice greaves",
  "on my way, WTB lionheart helm", -- this "my" says nothing about the helm
  "my guild tank wants a lionheart helm, LF crafter",
  -- This "for" belongs to the request, not to an owner.
  "looking for lionheart helm",
  "how much for lionheart helm",
  "how much for helm of valor",
  "LF crafter for lionheart helm",
  "LF crafters for devilsaur gloves",
  "LF crafter, searching for lionheart helm",
  "LF crafter, seeking for lionheart helm",
  "LF maker for lionheart helm",
  "need mats for lionheart helm",
  "need materials for helm of valor",
  "LF plans for lionheart helm, back in 5",
  "LF plans for lionheart helm back in 5",
  "WTB pattern for devilsaur gloves",
  "anyone have recipe for lionheart helm",
}

local function testNamedItems()
  for _, flavor in ipairs({ "forever", "era" }) do
    local ns = openIndex(flavor)
    expectAll(ns, "stop:nomatch", FOREIGN)
    expectAll(ns, "stop:nomatch", FOREIGN, MAGE)
    expectAll(ns, "stop:nomatch", FOREIGN, WARRIOR)
  end
end

local function testStillAsked()
  local ns = openIndex("forever")
  local lines = {
    "LF epic helm",
    "WTB good bag",
    "LF caster belt",
    "LF pirate boots",
    "WTB santa robe",
    "LF lionheart helm and robe", -- the robe is any robe
    "LF robe, lionheart helm",
    "WTB robe and helm of valor",
    -- Punctuation parts the name from the slot word.
    "LF lionheart, helm",
    "LF lionheart. helm",
    "LF devilsaur - boots",
    "LF helm, of valor",
    "LF helm of, valor",
    "LF helm of the, magister",
    "LF helm for valor",
    -- The customer's own item is to be worked on, or its slot is what they want.
    "LF help on my lionheart helm",
    "LF something for devilsaur gloves",
    "LF someone for lionheart helm",
    "LF someone who is looking, for lionheart helm",
    "looking for something for lionheart helm",
    "LF someone with mats, for lionheart helm",
    "LF something onto devilsaur gloves",
    "LF something on my black dragonscale gloves",
    "LF something to my helm of valor",
    -- Plain words that are names as well.
    "LF devout gloves",
    "LF titanic leggings",
    "LF rocket boots",
    "LF steel belt",
    "LF obsidian belt",
    "LF robe of the elements",
    -- A bag and an everyday word are no armor of that name.
    "LF lionheart bag",
    "LF crafter hood of valor",
    -- The line names the crafter.
    "LF tailor lionheart helm",
  }
  expectAll(ns, GEAR, lines)
  expectAll(ns, GEAR, lines, MAGE)
  local result = Fixture.expect(ns, "LF tailor lionheart helm", GEAR)
  Assert.equal(Fixture.why(result), "lf+helm")
  expectAll(ns, "item:enchant gloves - agility", {
    "LF agility on my devilsaur gloves",
    "LF agility devilsaur gloves",
    "WTB agility for gloves of valor",
    "looking for agility for devilsaur gloves",
    "how much for agility on devilsaur gloves",
    "LF agility, have mats for devilsaur gloves",
  })
end

-- A crafter who has a recipe with the word hears of it, and only that word is let through.
local function testKnownRecipe()
  local ns = openIndex("forever", function(db)
    db.characters["Smith-Realm"] = Fixture.character({ BS }, { [504] = { item = 504, name = "Lionheart Helm", prof = BS } })
  end)
  expectAll(ns, "item:504", { "WTB lionheart helm", "LF helm of lionheart" })
  expectAll(ns, "stop:nomatch", { "WTB justice greaves", "WTB mithril boots" })
end

-- A smith with two mithril helms: the word is in names people here make, so "helm" asks for one of them.
local function testKnownWord()
  local ns = openIndex("forever", function(db)
    Fixture.items[6061], Fixture.items[6062] = { "INVTYPE_HEAD", 4, 4 }, { "INVTYPE_HEAD", 4, 4 }
    db.characters["Smith-Realm"] = Fixture.character({ BS }, {
      [6061] = { item = 6061, name = "Mithril Dome", prof = BS },
      [6062] = { item = 6062, name = "Mithril Visor", prof = BS },
    })
  end)
  expectAll(ns, "profession:" .. BS, { "LF mithril helmet", "LF helm of mithril" })
  expectAll(ns, "stop:nomatch", { "WTB lionheart helm" })
end

-- The slot word still says which piece of a set of names is wanted.
local function testChoosesPiece()
  local ns = openIndex("forever", function(db)
    local recipes = db.characters["Tai-Realm"].recipes
    recipes[6005].name, recipes[6007].name = "Black Dreamweave Boots", "Black Dreamweave Mitts"
  end)
  expectAll(ns, "item:6007", { "LF black dreamweave gloves", "LF black dreamweave devilsaur gloves", "LF black dreamweave gloves of valor" })
end

-- The slot word is back for the steps behind step 4.4: a misspelled short name still finds its second word.
local function testShownAgain()
  local ns = openIndex("forever", function(db)
    db.characters["Tai-Realm"].recipes[1] = { name = "Glimmerweave Pouch", prof = TAILOR }
  end)
  expectAll(ns, "item:glimmerweave pouch", { "LF glimmerweeve lionheart helm" })
  expectAll(ns, "stop:nomatch", { "LF glimmerweeve lionheart" })
end

-- Retail tailors make items with some of these words, so nothing is hidden there.
local function testRetail()
  local ns = openIndex(nil)
  expectAll(ns, GEAR, { "WTB lionheart helm", "LF helm of valor", "WTB black dragonscale helm" })
  Assert.equal(next(ns.ItemNames.words), nil)
end

return function()
  testNamedItems()
  testStillAsked()
  testKnownRecipe()
  testKnownWord()
  testChoosesPiece()
  testShownAgain()
  testRetail()
  Wow.reset()
end
