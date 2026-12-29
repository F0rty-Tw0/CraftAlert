local Wow = require("tests.helpers.wow")
local Fixture = require("tests.helpers.matcher_fixture")

-- The customer's own bags ("mats in my bags", "my bags are full") are no wanted piece: the line goes to who makes
-- the rest of it, on every flavor.
local BS, LW, TAILOR, ENCH = Fixture.BS, Fixture.LW, Fixture.TAILOR, Fixture.ENCH
local character, expect = Fixture.character, Fixture.expect

local WARRIOR = "Player-1-W"

-- plate: belt and helm, and a one-handed sword. leather: helm. cloth: robe, a cloak and two bags.
local function load(flavor)
  local ns = Fixture.load(flavor)
  Fixture.items[611] = { "INVTYPE_ROBE", 4, 1 }
  Fixture.items[613], Fixture.items[614] = { "INVTYPE_BAG", 1, 0 }, { "INVTYPE_BAG", 1, 0 }
  Fixture.itemIndex(ns, function(db)
    db.characters["Smith-Realm"].recipes = {
      [1] = { item = 501, name = "Thick Girth", prof = BS },
      [2] = { item = 504, name = "Radiant Crown", prof = BS },
      [9] = { item = 910, name = "Dazzling Mithril Rapier", prof = BS },
    }
    db.characters["Alt-Realm"] = nil
    db.characters["Lw-Realm"] = character({ LW }, { [3] = { item = 702, name = "Hidemaw Cowl", prof = LW } })
    db.characters["Tai-Realm"] = character({ TAILOR }, {
      [4] = { item = 611, name = "Silk Gown", prof = TAILOR },
      [5] = { item = 606, name = "Silk Drape", prof = TAILOR },
      [6] = { item = 613, name = "Silk Pack", prof = TAILOR },
      [7] = { item = 614, name = "Spun Satchel", prof = TAILOR },
    })
    db.characters["Ench-Realm"] = character({ ENCH }, {
      [8] = { name = "Enchant Boots - Swiftness", prof = ENCH },
      [10] = { name = "Enchant Weapon - Fiery Weapon", prof = ENCH },
    })
  end)
  Fixture.stubClasses({ [WARRIOR] = "WARRIOR" })
  return ns
end

local function testOwn(ns)
  for _, talk in ipairs({
    "have the mats in my bags",
    "mats in my bags",
    "mats in bags",
    "mats in bag",
    "mats are in the bag",
    "got everything in my bag",
    "mats ready in bags, back in 5",
    "mats ready in bags back in 5",
    "my bags are full",
    "my bag is full",
    "bags full of mats",
    "bags of gold for tip",
    "bag of gold for you",
    "will tip a bag",
    "mats in my linen bags",
    "tip in bags",
    "iron bars in bags",
    "got mats in bank and bags",
    "mats in bags and bank",
    "mats on me in bags",
    "my bags have the mats",
    "my bag has the mats",
    "bags are full",
    "full bags of mats",
    "i have bags too",
    "ive got bags too",
    "tips in bags",
    "payment in bags",
    "mats in bank/bags",
    "my bags have all mats",
    "will trade bags",
    "i have bag mats",
    "i have bag mats, back in 5",
    "i have bag mats back in 5",
  }) do
    for _, sep in ipairs({ ", ", " " }) do
      expect(ns, "LF plate helm" .. sep .. talk, "item:504")
      expect(ns, "WTB plate belt" .. sep .. talk, "item:501")
      expect(ns, "LF leather helm" .. sep .. talk, "item:702")
      expect(ns, "LF helm" .. sep .. talk, "item:504", nil, WARRIOR)
      if not string.find(talk, "back in 5", 1, true) then -- a weapon beside "back" is silent without a bag too
        expect(ns, "WTB 1h sword" .. sep .. talk, "item:910")
      end
    end
  end
  expect(ns, "LF leather hood, mats in my bags", "item:702")
  local bare = Fixture.outcome(ns, "LF crafter", WARRIOR)
  expect(ns, "LF crafter, mats in my bags", bare, "still a bare line, which leads for the sender's armor", WARRIOR)
  expect(ns, "LF someone to talk to, my bags are full", "stop:nomatch")
  expect(ns, "LF dungeon group, bags are full", "stop:nomatch")
  expect(ns, "WTB plate belt, have bags too", "item:501")
  expect(ns, "WTB plate belt, bags have all mats", "item:501")
  -- "One" and "more" of something else ask for no bag.
  for _, line in ipairs({
    "LF one more tank, my bags are full",
    "LF1M need one more tank my bags are full",
    "LF someone to talk to, my bags are full, one sec",
    "LF a better group, bags are full",
    "LF tank, last slot, my bags are full",
    "LF someone, got mats in bank and bags",
    "LF shield, will trade bags", -- what is asked for has no crafter here, and the bag is still pay
    "LF tank, 2 slots left, will be back, bags of gold for tip",
    "LF raid for upgrades, my bags are full",
    "LF raid, my bags are full of upgrades",
    "LF tank, my bags are full, need upgrades",
    "LF tank, bags are full, need 2",
    "LF raid, need 2, my bags are full",
    "need 2 for strat, my bags are full",
    "LF someone to talk to, my bags are full, need 2 min",
    "LF someone to talk to, my bags are full, need 5g",
    "LFM ubrs, my bags are full, need 2",
    "LF1M ubrs, bags are full, need 1",
    "anyone up for ubrs, my bags are full, need upgrades",
    "LF warlock, bags are full, need 2",
    "anyone up for a bg, need 2, my bags are full",
    "my bags are full, need 2 ore",
    "bags are full, LFM ubrs, need 2",
    "bags are full, all i need? 2",
    "my bags are full, LF2M ubrs, need 2",
    "my bags are full, need 1, LF1M strat",
    "my bags are full, LF 2M ubrs, need 2",
    "bags are full, WTB 5 |cffffffff|Hitem:999::::|h[Strange Dust]|h|r",
    "bags are full, WTB 5 [Strange Dust]",
    "bags are full, need 2 |Hquest:12:60|h[Lost Supplies]|h",
    "LF healer, 1slot left, my bags are full",
    "LF healer, 1 slot left, my bags are full",
    "LF shield, i have bag mats",
  }) do
    expect(ns, line, "stop:nomatch")
  end
  -- A bare "LF crafter" leads for the sender's armor before a bag that is no more than pay or talk.
  local hasLead = bare ~= "stop:nomatch" -- retail has none
  local bareTalk = {
    "will trade bags",
    "my bags are full, one sec",
    "my bags have the mats",
    "i have bags, mats ready",
    "i have bags + mats",
    "i have bags - mats ready",
    "my bags are full, need 2",
    "my bags are full, need a new one",
  }
  for _, talk in ipairs(hasLead and bareTalk or {}) do
    expect(ns, "LF crafter, " .. talk, bare, nil, WARRIOR)
  end
  -- Right behind a short name the bag is no slot word that rules the name out.
  for _, talk in ipairs({ "bags full of iron", "bags of gold for tip", "bags are full" }) do
    expect(ns, "LFC mithril rapier " .. talk, "item:910")
  end
  -- A bag that is out of the way still completes a misspelled one-word name.
  expect(ns, "LF fierry, mats in my bags", "item:enchant weapon - fiery weapon")
  expect(ns, "LF fiery bags of gold for tip", "item:enchant weapon - fiery weapon")
end

local function testWanted(ns)
  for _, line in ipairs({
    "LF bags",
    "LF bags, mats in my bags",
    "LF robe and bag",
    "LF robe and bags, back in 5",
    "LF robe and bags back in 5",
    "LF bag and cloak",
    "LF plate helm and bags",
    "need my bags made",
    "craft me my bags, need two",
    "LF someone interested in bags",
    "LF someone skilled in bags",
    "LF someone in org for bags",
    "LF bags full mats",
    "LF bags of any kind",
    "LF someone for my bags",
    -- The old bag is the reason for a new one.
    "my bag is full need a new one",
    "my bag is full, need a new one",
    "my bag is full anyone make bigger ones",
    "my bags are full, can someone make bigger ones",
    "need bigger ones my bags are full",
    "my bags are full, need more, back in 5",
    "bags are full need bigger",
    -- Nothing else is asked for, so the bag is no pay.
    "I need a trade bag",
    "anyone trading bag",
    "anyone trading bags?",
    "LF someone to trade runecloth bags with",
    "anyone give bags for mats?",
    "anyone have bags?",
    -- The customer has the mats, not the bag.
    "LF crafter for my bag have mats",
    "who can craft my bag has mats",
    "need someone to craft my bag has to be cheap",
    "LF someone to craft my bags have mats",
    "LF someone for my bags have mats",
    "need someone to make my bag have all mats",
    "LF bags have all mats",
    "my bag has only 6 slots, need better",
    -- More ways to ask for the new bag.
    "bags are full, can anyone craft me some",
    "my bags are full can anyone craft me some",
    "bags are full, need 14 slot",
    "bags are full WTB 16 slotter",
    "bags are full lf new",
    "bags are full need upgrades",
    "bags are full, need 2",
    "my bag is full, need upgrades",
    "anyone? my bags are full, need 14slot",
    "my bags are full, wtb 4",
    "bags are full need 4 pls",
    "my bags are full, need 2, back in 5",
    "my bags are full, need 2, back in 5m",
    "bags are full, anyone make 14slot",
    "my bags are full, need new",
    "my bags are full, need better, back in 5",
    "bags are full who can make some",
    "my bags are full need one more",
    "my bags are full, need one. help pls",
    "LF plate helm and bags have all mats",
    -- Room in both is asked for.
    "need bag and bank slots",
    "need bank and bag slots",
    "WTB 4 bags and bank space",
    "LF bags and bank",
    "LF someone to craft bags and bank",
  }) do
    expect(ns, line, "profession:" .. TAILOR)
  end
  -- What the customer has is for the bag, so the line is no bare "LF crafter" for a warrior's plate.
  for _, line in ipairs({
    "LF crafter, i have bag mats",
    "LF crafter i have the bag mats, back in 5",
    "LF crafter, have mooncloth bag materials",
    "LF crafter, i got bag pattern",
    "LF crafter, i have the bag recipe",
    "LF crafter, i have bag reagents",
    "LF crafter, i have bag-mats",
    "LF crafter, i have bag (mats)",
    "LF crafter, i have bags mats",
  }) do
    expect(ns, line, "profession:" .. TAILOR, nil, WARRIOR)
  end
end

return function()
  for _, flavor in ipairs({ "retail", "era", "forever" }) do
    local ns = load(flavor)
    testOwn(ns)
    testWanted(ns)
  end
  Fixture.items[611], Fixture.items[613], Fixture.items[614] = nil, nil, nil
  Wow.reset()
end
