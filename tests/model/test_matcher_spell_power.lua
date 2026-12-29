local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "Sp", "spellpower" and "spell power" are one stat, whichever of them the enchant's name holds. Only behind another
-- word of the name: "sp" alone says no enchant.
local BS, ENCH = Fixture.BS, Fixture.ENCH

return function()
  for _, flavor in ipairs({ "retail", "era", "forever" }) do
    local ns = Fixture.load(flavor)
    Fixture.items[920] = { "INVTYPE_2HWEAPON", 2, 5 }
    Fixture.itemIndex(ns, function(db)
      db.characters["Smith-Realm"].recipes[4] = { item = 920, name = "Iron Crusher", prof = BS }
      db.characters["Ench-Realm"] = Fixture.character({ ENCH }, {
        [21] = { name = "Enchant 2H Weapon - Mighty Spell Power", prof = ENCH },
        [22] = { name = "Enchant Gloves - Major Spellpower", prof = ENCH },
      })
    end)
    for _, line in ipairs({
      "LF mighty spell power 2h",
      "LF mighty spellpower 2h weapon",
      "LF mighty spellpower 2h",
      "LF mighty sp 2h",
      "LF mighty sp for my 2h",
      "LF 2h mighty sp, back in 5",
      "LF 2h mighty sp back in 5",
    }) do
      Fixture.expect(ns, line, "item:enchant 2h weapon - mighty spell power", flavor .. ": " .. line)
    end
    for _, line in ipairs({ "LF major spellpower gloves", "LF major spell power gloves", "LF major sp gloves", "LF major sp to gloves" }) do
      Fixture.expect(ns, line, "item:enchant gloves - major spellpower", flavor .. ": " .. line)
    end
    Fixture.expect(ns, "LF 2h sp", "item:920", "no name of an enchant")
    Fixture.expect(ns, "anyone with sp gear", "stop:nomatch")
  end
  Fixture.items[920] = nil
  Wow.reset()
end
