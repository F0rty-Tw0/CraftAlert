local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- "1h" and "2h" are weapon words and also times ("back in 2h"). As a time the word means nothing
-- to any step: not the weapon (4.4), not an enchant's slot (4.3), not an alias's companion (4.2)
-- and no partner for "back" (§6.4). Every other reading keeps the weapon.
local BS, TAILOR, ENCH = Fixture.BS, Fixture.TAILOR, Fixture.ENCH

return function()
  local ns = Fixture.load()
  Fixture.items[920] = { "INVTYPE_2HWEAPON", 2, 5 } -- two-handed mace
  Fixture.itemIndex(ns, function(db)
    db.characters["Smith-Realm"].recipes[3] = { item = 910, name = "Iron Edge", prof = BS }
    db.characters["Smith-Realm"].recipes[4] = { item = 920, name = "Iron Crusher", prof = BS }
    db.characters["Smith-Realm"].recipes[5] = { name = "Flask of the Titans", prof = BS }
    db.characters["Smith-Realm"].recipes[6] = { name = "Big Bag of Enchantment", prof = BS }
    db.characters["Smith-Realm"].recipes[8] = { name = "Ring of Silver", prof = BS }
    db.characters["Smith-Realm"].recipes[7] = { name = "Heavy Copper Maul", prof = BS }
    db.characters["Tai-Realm"] = Fixture.character({ TAILOR }, { [9] = { item = 606, name = "Silk Drapery", prof = TAILOR } })
    db.characters["Ench-Realm"] = Fixture.character({ ENCH }, {
      [21] = { name = "Enchant 2H Weapon - Agility", prof = ENCH },
      [22] = { name = "Enchant Weapon - Fiery Weapon", prof = ENCH },
      [23] = { name = "Enchant 2H Weapon - Lesser Impact", prof = ENCH },
    })
  end)
  local expect = Fixture.expect
  local function rows(outcome, lines)
    for _, line in ipairs(lines) do
      expect(ns, line, outcome, line)
    end
  end
  rows("stop:nomatch", {
    "anyone up for a raid in 1h?",
    "need 1 more dps, raid starts in 1h",
    "anyone know if servers are down for 2h?",
    "need help, back in 2h", -- nor does it partner "back"
    "need help, be back in 2h",
    "need healer for 2h",
    "need healer for the raid, 2h left",
    "anyone else dc 1h ago",
    "need tank 2h later",
    "any raid within 2h",
    "who died in the last 1h",
    "need tank for the next 2h",
    "need healer for like 2h",
    "need tank for over 2h",
    "back in 1-2h, need tank",
    "back in 1h-2h, need tank",
    "need tank for like 1-2h",
    -- Everyday words that are slot words, right after the time.
    "need tank in 1h, back soon",
    "need tank in 1h back soon",
    "need tank in 1h head to org",
    "need tank for 2h ring me",
    "need tank, 1h left, hand over the gold",
    "need tank 2h later hand over the gold",
    "need tank in 2h, weapon broke", -- a weapon noun after punctuation is another thought
    "need tank for 2h - back in 5",
    "need tank for 2h with good gear",
    "need tank for 2h, agility gear helps", -- so is a stat word, and a time stays one without a want behind it
    "need tank for 2h, greater good and all",
    "need tank for 2h 5g",
    "need tank for 2h at most",
    "need tank for 2h back in 5",
    "need tank for 2h, back in 5",
    "need tank for 2h head to org",
    "raid in 1h agility pots ready, need tank",
    "back in 2h agility gear on, need tank",
    -- Steps 4.2 and 4.3.
    "anyone seen fiery, back in 2h",
    "need agility gear, raid in 2h",
  })
  rows("item:920", {
    "LF 2h",
    "LF 2h mace",
    "LF 2h, back in 5",
    "LF 2h back in 5",
    "WTB 2h pst",
    "LF 2h weapon crafter",
    "looking for 2h",
    "looking for 2h mace",
    "LF crafter for 2h",
    "LF BS for 2h",
    "LF crafter with good recipes for 2h",
    "need a weapon for 2h",
    "need someone for 2h weapon",
    "LF someone in org for 2h mace",
    "LF smith skilled in 2h weapons", -- the noun right after it says weapon
    "WTB another 2h",
    -- Punctuation between the two words: two thoughts.
    "LF someone in, 2h",
    "LF 2h. later",
    "LF 2h, left my gold in the bank",
    "LF someone in, like 2h",
    "LF someone in like, 2h",
    "LF someone in, 1-2h",
    "LF someone in 1, 2h",
    "LF someone in 1 2h", -- one two-hander: only a hyphen makes a range
    "LF something like 2h",
    "LF someone in 1-2h weapons",
    -- A time beside a real want leaves the want alone.
    "LF 2h mace, offline in 1h",
    "LF 2h mace in 1h",
    "LF mace, offline in 2h",
  })
  rows("item:910", { "LF 1h sword", "LF 1h", "looking for 1h", "LF sword for 1h", "LF sword, raid in 2h" })
  rows("item:910", { "LF 1h left hand", "LF 1h left-hand" }) -- the left hand, not an hour left
  rows("item:enchant 2h weapon - agility", { "LF agility for 2h", "LF 25 agi for 2h", "LF agility for like 2h" })
  -- What the weapon is wanted for may stand behind it.
  rows("item:enchant 2h weapon - agility", {
    "need someone for 2h agility",
    "LF someone for 2h agi, have mats",
    "anyone for 2h agility?",
    "anyone around for 2h agility back in 5",
    "anyone around for 2h agility, back in 5",
    "LF someone for 2h 25 agi",
    "LF someone for 2h +25 agility",
    "LF someone for 2h 25agi",
    "LF someone for 2h wep agi",
    "need someone for 2h weap agility",
    "LF someone for 2h wpn agi, back in 5",
    "LF someone for 2h with agility",
    "LF someone for 2h - agility",
    "LF someone for 2h (agility)",
    "LF someone for 2h with 25 agi",
    "LF someone for 2h (25 agi)",
    "LF someone for 2h - 25 agi",
    "LF someone for 2h: agility",
    "LF someone for 2h + agi",
    "LF someone for 2h [agility]",
    "LF someone for 2h with some agility",
    "anyone on for 2h agility?",
    "anyone here for 2h agility?",
    "need tank for 2h +25 agi",
    "need tank for 2h agility, edge",
  })
  rows("item:enchant weapon - fiery weapon", { "need someone for 1h fiery", "need someone for 1h wep fiery" })
  rows("item:enchant 2h weapon - lesser impact", { "need someone for 2h impact", "need someone for 2h lesser impact" })
  -- Right behind "someone" a word of a recipe's name is enough, unless it is an everyday word.
  rows("item:heavy copper maul", { "LF someone for 2h copper", "LF someone for 2h copper, back in 5", "LF someone for 2h copper back in 5" })
  rows("item:910", { "LF someone for 1h iron", "LF someone for 1h blade", "need someone for 1h blades, edge" })
  rows("stop:nomatch", {
    "need someone for 2h of farming",
    "need someone for 2h, copper is there",
    "need someone for 2h back in 5",
    "need someone for 2h big raid",
    "need someone for 2h ring me",
    "need tank for 2h major, agility gear",
    "need tank for 2h with agility gear",
    "need tank for 2h with some agility pots",
    -- What a tank or healer should bring.
    "LF tank for 1h with 490 defense",
    "LF tank for 1h (490 def), back in 5",
    "LF tank for 1h - 490 defense",
    "LF healer for 2h with 500 healing back in 5",
    "need healer for 2h with spirit",
    "need rdps for 2h with agility",
    "LF tank in 1h blades edge",
    "LF tank for 1h blades edge",
    "LF someone for 1h blades edge",
    "anyone for 1h blades-edge?",
  })
  rows("item:920", { "need someone for 2h spear" }) -- no two-hander but the mace is known
  rows("item:enchant weapon - fiery weapon", { "LF fiery for 2h" })
  rows("profession:" .. BS, { "LF BS, back in 2h" })
  -- A word that only starts or ends some recipe's name, or a rank of nothing, leaves "for 2h" a time.
  rows("item:501", {
    "LF plate belt, on for 2h of course",
    "LF plate belt im here for 1h of farming",
    "LF plate belt on for 2h big raid",
    "LF plate belt on for 2h major lag",
    "LF someone who can make plate belt, on for 1h the latest",
    "LF plate belt im on for 1h the most",
    "LF plate belt, here for 1h with agility pots",
    "LF plate belt, on for 1h - defense later",
    "LF plate belt, on for 1h blade run",
    "LF plate belt im on for 1h agility run",
  })
  Fixture.items[920] = nil
  Wow.reset()
end
