local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local FlavorCompat = ns.FlavorCompat or require("CraftAlert.Core.FlavorCompat")
local Slicer = ns.Slicer or require("CraftAlert.Core.Slicer")
local TableKit = ns.TableKit or require("CraftAlert.Core.TableKit")
local Index = ns.Index or require("CraftAlert.Model.Index")
local Known = ns.CannotMakeKnown or require("CraftAlert.Model.CannotMakeKnown")
local Answers = ns.CannotMakeAnswers or require("CraftAlert.Model.CannotMakeAnswers")
local Words = ns.CannotMakeWords or require("CraftAlert.Model.CannotMakeWords")
local EnchantAsk = ns.EnchantAsk or require("CraftAlert.Model.EnchantAsk")

-- Forever: the saved recipe lists minus what the enabled characters can make, as the small tables
-- the "nobody here can make it" check reads. Every answer is worked out here, so a chat line only
-- looks up. An answer is true (nobody can make it) or absent, and absent keeps the alert.
-- Build is pure; the job below it keeps the lookup of the current index up to date.
local CannotMakeLookup = {}

local pairs, ipairs, next, type = pairs, ipairs, next, type
local gsub, match = string.gsub, string.match
local max = math.max

local ENCHANTING = Words.ENCHANTING

-- A list of another game build may name recipes that changed: that profession never silences.
local function currentLists(db, build)
  local lists = {}
  for prof, listed in pairs(db.catalog or {}) do
    if listed.build == build then
      lists[prof] = listed
    end
  end
  return lists
end

-- prof: the profession when a link to the recipe can be refused, else nil. Of two recipes of one name
-- the one that cannot be refused stands for the item that teaches it: that may be the one asked for.
local function addLink(out, id, phrase, prof)
  local other = out.ids[phrase]
  out.links[id] = prof
  if other == nil or out.links[other] then
    out.ids[phrase] = id
  end
end

-- row = { name, prof, muted? }. Enchants get answers per slot class; any other recipe is asked for by
-- its full name or a link, so its phrase holds just the profession. A muted recipe is refused by
-- its full name even when that could be short for a known one.
local function addRecipe(out, book, id, row, text)
  local phrase = Words.Normalize(row.name)
  if book.live[id] or book.live[phrase] then
    return
  end
  if row.prof == ENCHANTING and Words.EnchantParts(row.name) then
    addLink(out, id, phrase, Answers.AddEnchant(out, book, row, text) and ENCHANTING or nil)
    return
  end
  addLink(out, id, phrase, row.prof)
  if out.phrases[phrase] == nil and (row.muted or not Answers.MayBeShort(book.withWord, phrase, false)) then
    out.phrases[phrase] = row.prof
  end
end

local function canSilence(book, prof)
  return book.has[prof] and not book.doubt[prof]
end

local function addListed(out, book, lists, pause)
  for prof, listed in pairs(lists) do
    for _, id in ipairs(canSilence(book, prof) and TableKit.KeysOf(listed.names) or {}) do
      local name = listed.names[id] -- nil: removed since the keys were copied
      if name and not book.muted[id] then
        addRecipe(out, book, id, { name = name, prof = prof }, listed.texts and listed.texts[id])
      end
      pause()
    end
  end
end

-- A muted recipe is one nobody can make, under the same terms: a current list and no doubt.
local function addMuted(out, book, lists, pause)
  for id, row in pairs(book.muted) do
    local listed = lists[row.prof]
    if listed and canSilence(book, row.prof) then
      addRecipe(out, book, id, row, listed.texts and listed.texts[id])
    end
    pause()
  end
end

-- → whether the want can silence anything. Its false answers stay: they tell a slot somebody serves from
-- one that has no such enchant (CannotMake reads the difference).
local function isUseful(want)
  Answers.SettleWeapon(want)
  for _, value in pairs(want) do
    if value == true then
      return true
    end
  end
  return false
end

-- Drops the wants that can silence nothing.
local function prune(map, pause)
  for key, want in pairs(map) do
    if type(want) == "table" and not isUseful(want) then
      map[key] = nil
    end
    pause()
  end
end

-- The items that only refused recipes make. Another recipe for the same item keeps it out: somebody here
-- may make it by that one.
local function addItems(out, lists, pause)
  local taken = {}
  for _, listed in pairs(lists) do
    for id, itemID in pairs(listed.items or {}) do
      taken[itemID] = taken[itemID] or out.links[id] == nil
      out.items[itemID] = not taken[itemID] and id or nil
      pause()
    end
  end
end

-- First word -> the most words of a phrase that begins with it.
local function addStarts(out, pause)
  for phrase in pairs(out.phrases) do
    local first = match(phrase, "^%S+")
    local _, spaces = gsub(phrase, " ", "")
    out.starts[first] = max(out.starts[first] or 0, spaces + 1)
    pause()
  end
end

-- Pure. opts = { build = game build, now = time() }; pause as in Index.Build. → lookup, or nil when
-- nothing can be silenced and no enchant can be named by its amount:
--   phrases  [normalized name] -> professionKey, or for an enchant { prof, any = answer, [class] = answer?,
--            from = "name"?, percents = { [percentage] = { any = true, [class] = true } }? }
--   starts   [first word of a phrase] -> the longest phrase from there, in words
--   amounts  [family][amount] -> { prof, any = answer, [class] = answer? }
--   links    [recipeID] -> professionKey
--   ids      [normalized name] -> recipeID, for the item that teaches the recipe
--   items    [itemID] -> recipeID, for a link to the item in any language
--   given, unread   what the known enchants give, for EnchantAsk.Find (see EnchantAsk.Given)
--   blind    [recipe slot] -> true: a known enchant there has no text yet, so given may lack it
-- An answer is true (nobody can make it) or false, and nil for a class no such enchant goes on. `any` is
-- the answer when the line names no slot.
function CannotMakeLookup.Build(db, opts, pause)
  pause = pause or Slicer.NoPause
  local lists = currentLists(db, opts.build)
  local book = Known.Read(db, lists, opts.now, pause)
  local enchanting = lists[ENCHANTING]
  local texts = enchanting and enchanting.texts
  book.offered = Known.Offered(book.known, texts, pause)
  book.withWord = Answers.KnownByWord(book.known, pause)
  local out = { phrases = {}, starts = {}, amounts = {}, links = {}, ids = {}, items = {} }
  out.given, out.unread = EnchantAsk.Given(book.known, texts, pause)
  out.blind = book.offered.blind
  addListed(out, book, lists, pause)
  addMuted(out, book, lists, pause)
  addItems(out, lists, pause)
  prune(out.phrases, pause)
  for _, byAmount in pairs(out.amounts) do
    prune(byAmount, pause)
  end
  addStarts(out, pause)
  return (next(out.links) or next(out.phrases) or next(out.given)) and out or nil
end

local JOB = "lookup"
local LOCALES = { enUS = true, enGB = true } -- the word tables of the check are English

local savedDb = nil
local latestStart = nil -- the token of the latest Request that started a job

-- Forever in English only. Read at each call.
function CannotMakeLookup.IsOn()
  local getLocale = _G["GetLocale"]
  return FlavorCompat.isForever and type(getLocale) == "function" and LOCALES[getLocale()] == true
end

-- Builds the lookup of the current index in a Slicer job; a running one starts over. The present
-- lookup stays until the new one is ready, so call Drop when it may silence too much.
function CannotMakeLookup.Request()
  local index = Index.Current()
  if savedDb == nil or index == nil or not CannotMakeLookup.IsOn() then
    return
  end
  local start = {}
  latestStart = start -- before Slicer.Run, which cancels the running job: see onCancel
  local function work(pause)
    return CannotMakeLookup.Build(savedDb, { build = FlavorCompat.GameBuild(), now = _G["time"]() }, pause)
  end
  local function onDone(lookup)
    if Index.Current() == index then -- else the job of the newer index brings its own
      index.cannot = lookup
    end
  end
  -- Runs after an error and also when a newer start replaces this job. Only the error clears the
  -- lookup, so that the lines alert; in a restart this token is no longer the latest.
  local function onCancel()
    if latestStart == start then
      index.cannot = nil
    end
  end
  Slicer.Run(JOB, work, onDone, onCancel)
end

-- For a change after which the present lookup could silence a request someone can now fill: every
-- line alerts until the new lookup is ready.
function CannotMakeLookup.Drop()
  local index = Index.Current()
  if index ~= nil then
    index.cannot = nil
  end
  CannotMakeLookup.Request()
end

-- Called once, before the first index build. It subscribes Request to the index rebuilds itself, so
-- the caller must not.
function CannotMakeLookup.Configure(db)
  savedDb = db
  Index.OnRebuilt(CannotMakeLookup.Request)
end

ns.CannotMakeLookup = CannotMakeLookup
return CannotMakeLookup
