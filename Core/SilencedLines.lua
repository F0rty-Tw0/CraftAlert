local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Localization = ns.Localization or require("CraftAlert.Core.Localization")
local ChatPrint = ns.ChatPrint or require("CraftAlert.Core.ChatPrint")
local PlayerName = ns.PlayerName or require("CraftAlert.Core.PlayerName")
local SavedState = ns.SavedState or require("CraftAlert.Persistence.SavedState")
local Ledger = ns.Ledger or require("CraftAlert.Model.Ledger")

-- The last chat lines the "nobody can make it" check stopped (Forever), for `/ca silenced` and the
-- ledger line's tooltip (UI/LedgerStrip.lua), in `db.silenced`: { at, sender, text, test }, oldest
-- first, at most SavedState.MAX_SILENCED, each for SavedState.SILENCED_SECONDS. A new row counts in
-- the ledger; a `/ca test` line (`test`) never does, and SavedState.Load drops it.
local SilencedLines = {}

local ipairs = ipairs
local remove = table.remove

---@type table
local db = nil

-- Drops the rows that are too old, or dated in the future (the clock was set back).
local function dropOld(rows)
  local now = _G["time"]()
  for i = #rows, 1, -1 do
    local age = now - rows[i].at
    if age < 0 or age > SavedState.SILENCED_SECONDS then
      remove(rows, i)
    end
  end
end

-- Takes out and returns the row of this sender and text, or nil.
local function take(rows, sender, text)
  for i, row in ipairs(rows) do
    if row.sender == sender and row.text == text then
      return remove(rows, i)
    end
  end
  return nil
end

-- The same sender with the same text again: its row moves to the end with the new time and does not
-- count again. A test row's first real line counts; a real row stays real.
function SilencedLines.Add(sender, text, isTest)
  local name = PlayerName.Normalize(sender)
  if db == nil or name == nil or text == nil or text == "" then
    return
  end
  local rows = db.silenced
  dropOld(rows)
  local before = take(rows, name, text)
  if #rows >= SavedState.MAX_SILENCED then
    remove(rows, 1)
  end
  local wasReal = before ~= nil and not before.test
  rows[#rows + 1] = { at = _G["time"](), sender = name, text = text, test = isTest and not wasReal or nil }
  if not isTest and not wasReal then
    Ledger.Add("silenced")
  end
end

-- The rows that still show, oldest first: the live list, not to be changed. Empty before Install.
function SilencedLines.Rows()
  if db == nil then
    return {}
  end
  dropOld(db.silenced)
  return db.silenced
end

-- "14:05 Name: message". Joined, never used as a format: the chat text can hold a percent sign.
function SilencedLines.RowText(row)
  return _G["date"]("%H:%M", row.at) .. " " .. PlayerName.Display(row.sender) .. ": " .. row.text
end

function SilencedLines.Print()
  local rows = SilencedLines.Rows()
  if #rows == 0 then
    ChatPrint.Line(Localization.Text("Nothing was silenced in the last day."))
    return
  end
  ChatPrint.Line(Localization.Text("Silenced in the last day, newest last:"))
  for _, row in ipairs(rows) do
    ChatPrint.Line(SilencedLines.RowText(row))
  end
end

-- Bootstrap, at PLAYER_LOGIN beside Ledger.Install.
function SilencedLines.Install(accountDb)
  db = accountDb
end

ns.SilencedLines = SilencedLines
return SilencedLines
