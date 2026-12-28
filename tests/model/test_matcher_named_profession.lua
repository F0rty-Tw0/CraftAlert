local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- A profession named in the line beats a partial hit (an alias, a typo or stat + slot) on another
-- profession's recipe ("lf enchanter tb cloak mooncloth" and a tailor's Mooncloth Wraps). A full
-- name and a link still win: they name the item itself.
local BS, ENCH, TAILOR, LW = Fixture.BS, Fixture.ENCH, Fixture.TAILOR, Fixture.LW
local character, expect = Fixture.character, Fixture.expect

-- User ruling 2026-12-27: beside gear the customer's own character is no profession asked for, in
-- step 4.4 ("LF bags for my bs alt" went to the smith) and in step 4.6 when no tailor is known.
local function testOwnCharacterGear()
  local ns = Fixture.load()
  Wow.stub("C_Item", {
    GetItemInfoInstant = function(itemID)
      if itemID == 2001 then
        return itemID, "type", "subtype", "INVTYPE_BAG", 0, 1, 0
      elseif itemID == 2002 then
        return itemID, "type", "subtype", "INVTYPE_WAIST", 0, 4, 4
      end
    end,
  })
  local function setIndex(hasTailor)
    local db = ns.Defaults.Db()
    db.characters["Smith-Realm"] = character({ BS }, { [2] = { item = 2002, name = "Thorium Girdle", prof = BS } })
    db.characters["Ench-Realm"] = character({ ENCH }, { [3] = { name = "Enchant Weapon - Mongoose", prof = ENCH } })
    if hasTailor then
      db.characters["Tailor-Realm"] = character({ TAILOR }, { [1] = { item = 2001, name = "Netherwoven Pack", prof = TAILOR } })
    end
    ns.Matcher.SetIndex(ns.Index.Build(db, db.settings, { ownKey = "Me-Realm" }))
  end
  setIndex(true)
  expect(ns, "LF bags", "item:2001")
  for _, line in ipairs({ "LF bags for my bs alt", "WTB bags for my enchanter", "LF bags, my bs is full", "LF bag for my new lvl 20 bs" }) do
    expect(ns, line, "item:2001")
  end
  expect(ns, "LF BS for my tailor, belt", "item:2002", "the profession they ask for still counts")
  expect(ns, "LF tailor for bags", "item:2001")
  expect(ns, "LF someone for my bs order, bags", "profession:" .. BS, "an order names it")
  -- Two lines in a row with the word at the same place: nothing stays from the first.
  expect(ns, "LF bags for my bs", "item:2001")
  expect(ns, "LF bags now from bs", "profession:" .. BS)
  -- "my ench on ..." is the job; "my ench" alone is a character.
  for _, line in ipairs({ "LF someone to do my ench on my sword", "LF someone for my ench on bracers", "need someone to do my ench on belt" }) do
    expect(ns, line, "profession:" .. ENCH)
  end
  expect(ns, "LF bags for my ench", "item:2001")
  expect(ns, "LF bags for my ench, on now", "item:2001", "a comma ends it")
  expect(ns, "LF bags for my ench alt", "item:2001")
  setIndex(false)
  expect(ns, "LF bags for my bs alt", "stop:nomatch", "no smith makes bags")
  expect(ns, "WTB bags for my enchanter", "stop:nomatch")
  expect(ns, "looking for bs alt to make plate legs", "profession:" .. BS, "the alt they look for")
  expect(ns, "LF plate belt for my bs", "item:2002", "a belt the smith makes")
  expect(ns, "LF bs for my bags", "profession:" .. BS)
  expect(ns, "LF someone for my blacksmithing order, bags", "profession:" .. BS, "an order names it")
  -- Without gear in the line the character is all there is to go by.
  expect(ns, "LF crafter for my bs", "profession:" .. BS)
end

return function()
  testOwnCharacterGear()
  local ns = Fixture.load()
  local db = Fixture.db(ns)
  db.characters["Tailor-Realm"].recipes = {
    [31] = { name = "Green Silk Armor", prof = TAILOR },
    [32] = { name = "Bright Enchanting Hat", prof = TAILOR },
    [33] = { name = "Shadowweave", prof = TAILOR },
    [34] = { name = "Mooncloth Wraps", prof = TAILOR },
  }
  db.characters["Ench-Realm"].recipes[15] = { name = "Enchant Cloak - Defense", prof = ENCH } -- "cloak" lets "mooncloth" count
  db.characters["Lw-Realm"] = character({ LW }, { [41] = { name = "Rugged Cloak Kit", prof = LW } })
  ns.Matcher.SetIndex(Fixture.index(ns, db))
  expect(ns, "lf enchanter tb cloak mooncloth", "profession:" .. ENCH, "step 4.2, a one-word alias")
  expect(ns, "lf enchanter tb helm moonclotj", "profession:" .. ENCH, "step 4.5, by typo")
  expect(ns, "LF BS, green silk", "profession:" .. BS, "a two-word alias")
  expect(ns, "LF tailor +8 stam to chest", "profession:" .. TAILOR, "step 4.3, stat + slot")
  expect(ns, "LF engineer green silk", "stop:nomatch", "a profession no character has")
  -- The hit's own profession, or no profession at all: as before.
  expect(ns, "lf helm mooncloth", "item:mooncloth wraps")
  expect(ns, "lf cloak moonclotj", "item:mooncloth wraps", "step 4.5, by typo")
  -- "Armor" alone names no recipe, whichever one has the word in its name.
  expect(ns, "lf enchanter tb cloak 70 armor", "profession:" .. ENCH)
  expect(ns, "lf cloak armor", "stop:nomatch")
  expect(ns, "WTB green silk armor", "item:green silk armor")
  expect(ns, "WTB silk armor", "item:green silk armor")
  expect(ns, "LF tailor green silk", "item:green silk armor")
  expect(ns, "LF tailor or enchanter, green silk", "item:green silk armor", "one of the two named")
  expect(ns, "LF enchanter +8 stam to chest", "item:enchant chest - greater stamina")
  -- A profession word inside the hit itself names the item.
  expect(ns, "LF enchanting hat", "item:bright enchanting hat")
  -- The customer's own character ("for my bs alt") names no profession they ask for.
  expect(ns, "WTB mongoose for my bs alt", "item:enchant weapon - mongoose")
  expect(ns, "LF mongoose for my tailor", "item:enchant weapon - mongoose")
  expect(ns, "WTB mongoose for my alt tailor", "item:enchant weapon - mongoose")
  expect(ns, "WTB mongoose for my new bs alt", "item:enchant weapon - mongoose")
  expect(ns, "WTB mongoose for my lvl 70 bs", "item:enchant weapon - mongoose")
  expect(ns, "LF mongoose for my low lvl bs", "item:enchant weapon - mongoose")
  expect(ns, "LF mongoose for my 2nd tailor", "item:enchant weapon - mongoose")
  expect(ns, "LF mongoose for bs alt", "item:enchant weapon - mongoose", "for ... alt, without my")
  expect(ns, "anyone got a tailor alt that can make bags", "profession:" .. TAILOR, "an alt they ask for")
  expect(ns, "LF mongoose, my tailoring alt", "item:enchant weapon - mongoose")
  -- A second buyer word starts a second request: the profession of one says nothing about the other.
  expect(ns, "LF tailor for bag, LF mongoose", "item:enchant weapon - mongoose")
  expect(ns, "WTB mongoose, WTB flask, LF bs", "item:enchant weapon - mongoose")
  expect(ns, "LF crafter for my tailoring order", "profession:" .. TAILOR, "an order names it")
  expect(ns, "need my cloak enchanter, green silk", "profession:" .. ENCH, "a thing of theirs, then who they want")
  expect(ns, "LF BS for my tailor, green silk", "profession:" .. BS, "the one they ask for still counts")
  -- A full name and a link.
  expect(ns, "LF enchanter green silk armor", "item:green silk armor")
  expect(ns, "LF BS |cffffd000|Henchant:0|h[Shadowweave]|h|r", "item:shadowweave")
  Wow.reset()
end
