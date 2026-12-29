-- Fresh "cannot make" modules (spec cannot-make §4) over the ones Fixture.load gave.
--   CatalogFixture.load(ns, db)             -- configured with db, English client
--   CatalogFixture.load(ns, db, "deDE")     -- another client language: the check is off
--   CatalogFixture.load(ns)                 -- loaded but unconfigured
-- Call it after ProfessionList.Refresh and Index.Configure, and before ReadJob, ModernReader and
-- LearnWatcher are required: they keep the modules they find when they load.
local Wow = require("tests.helpers.wow")
local Fresh = require("tests.helpers.fresh")

local CatalogFixture = {}

function CatalogFixture.load(ns, db, locale)
  Wow.stub("GetLocale", function()
    return locale or "enUS"
  end)
  ns.CannotMakeLookup = Fresh.require("Model.CannotMakeLookup")
  ns.RecipeCatalog = Fresh.require("Professions.RecipeCatalog")
  ns.RecipeTexts = Fresh.require("Professions.RecipeTexts")
  if db then
    ns.CannotMakeLookup.Configure(db)
    ns.RecipeCatalog.Configure(db)
  end
end

return CatalogFixture
