local Assert = require("tests.helpers.assert")
local Fixture = require("tests.helpers.matcher_fixture")

-- The Forever recipe book of tests/fixtures/forever_book.lua as a saved list, one crafter who knows
-- its known rows, and the lookup on the live index.
--   local Book = require("tests.helpers.cannot_make_fixture")
--   local ns, db = Book.load()           -- Forever stubs, db with catalog and crafter, no index
--   local index = Book.start(ns, db)     -- index and lookup built, set on the Matcher
--   Book.load({ { 22749, 333, "Enchant Weapon - Spell Power", "...", false } })  -- a book of your own
--   Book.open(change, rows)              -- both steps; change(crafter, db) edits the book in between
--   Book.answer(ns, line)                -- "A": it alerts, "S": cannotMake, else the stop reason
--   Book.expectAll(ns, { { "S", line }, ... })
local Book = {}

Book.BUILD, Book.NOW, Book.CRAFTER = "64270", 2000000, "Crafter"
local ENCH, TAILOR = Fixture.ENCH, Fixture.TAILOR

function Book.load(rows)
  local ns = Fixture.load("forever")
  local db = ns.Defaults.Db()
  local catalog, recipes = {}, {}
  for _, prof in ipairs({ ENCH, TAILOR }) do
    catalog[prof] = { build = Book.BUILD, names = {}, texts = {} }
  end
  for _, row in ipairs(rows or require("tests.fixtures.forever_book")) do
    local id, prof, name, text, known = unpack(row)
    catalog[prof].names[id] = name
    catalog[prof].texts[id] = text or nil
    recipes[id] = known and { name = name, prof = prof } or nil
  end
  db.catalog = catalog
  db.characters[Book.CRAFTER] = Fixture.character({ ENCH, TAILOR }, recipes)
  return ns, db
end

function Book.lookup(ns, db, pause)
  return ns.CannotMakeLookup.Build(db, { build = Book.BUILD, now = Book.NOW }, pause)
end

function Book.start(ns, db)
  local index = ns.Index.Build(db, db.settings, {
    ownKey = "Me",
    professionOrder = function()
      return { ENCH, TAILOR }
    end,
  })
  index.cannot = Book.lookup(ns, db)
  ns.Matcher.SetIndex(index)
  return index
end

function Book.open(change, rows)
  local ns, db = Book.load(rows)
  if change then
    change(db.characters[Book.CRAFTER], db)
  end
  return ns, Book.start(ns, db)
end

function Book.answer(ns, line)
  if ns.Matcher.Match("trade", line, Fixture.SENDER) then
    return "A"
  end
  return ns.Matcher.lastStop == "cannotMake" and "S" or ns.Matcher.lastStop
end

function Book.expectAll(ns, cases)
  for _, case in ipairs(cases) do
    Assert.equal(Book.answer(ns, case[2]), case[1], case[2])
  end
end

return Book
