-- Synthetic CraftAlertDB for tools/sim.lua --db (Retail and Forever): one crafter per profession, so a line shows who
-- gets it. A smith with a plate belt and a one-handed sword, a tailor with a bag, an enchanter.
local function crafter(prof, name, recipes)
  return {
    source = "local",
    enabled = true,
    realms = { "OwnRealm" },
    professions = { [prof] = { name = name, primary = true, read = true } },
    recipes = recipes,
  }
end

return {
  schema = 1,
  settings = {},
  characters = {
    ["Crafter-OwnRealm"] = crafter(164, "Blacksmithing", {
      [9001] = { item = 190001, name = "Sim Plate Belt", prof = 164, bind = 2 },
      [9011] = { item = 190011, name = "Sim Iron Sword", prof = 164, bind = 2 },
    }),
    ["Tailor-OwnRealm"] = crafter(197, "Tailoring", {
      -- Binds, or the default settings would not track it ("Track unbound items" is off).
      [9101] = { item = 190010, name = "Sim Cloth Bag", prof = 197, bind = 2 },
    }),
    ["Enchanter-OwnRealm"] = crafter(333, "Enchanting", {
      [9201] = { name = "Enchant 2H Weapon - Agility", prof = 333 },
      [9202] = { name = "Enchant Chest - Stats", prof = 333 },
    }),
  },
  leads = {},
  ledger = {},
  recentGreeted = {},
  ui = {},
}
