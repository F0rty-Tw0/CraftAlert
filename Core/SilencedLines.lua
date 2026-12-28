local addonName, ns = ...
if type(ns) ~= "table" then
  ns = {}
end

local Localization = ns.Localization or require("CraftAlert.Core.Localization")
local ChatPrint = ns.ChatPrint or require("CraftAlert.Core.ChatPrint")
local PlayerName = ns.PlayerName or require("CraftAlert.Core.PlayerName")

-- The last chat lines the "nobody can make it" check stopped, for `/ca silenced` (Forever). In
-- memory only: a logout or /reload clears them.
local SilencedLines = {}

local ipairs = ipairs
local remove = table.remove

local MAX_ROWS = 20

local rows = {} -- { at, sender, text }, oldest first

-- The same sender with the same text again: its row moves to the end with the new time.
function SilencedLines.Add(sender, text)
  local name = PlayerName.Normalize(sender)
  if name == nil or text == nil or text == "" then
    return
  end
  for i, row in ipairs(rows) do
    if row.sender == name and row.text == text then
      remove(rows, i)
      break
    end
  end
  if #rows >= MAX_ROWS then
    remove(rows, 1)
  end
  rows[#rows + 1] = { at = _G["time"](), sender = name, text = text }
end

-- The chat text is joined, never used as a format: it can hold a percent sign.
function SilencedLines.Print()
  if #rows == 0 then
    ChatPrint.Line(Localization.Text("Nothing was silenced since login."))
    return
  end
  ChatPrint.Line(Localization.Text("Silenced since login, newest last:"))
  for _, row in ipairs(rows) do
    ChatPrint.Line(_G["date"]("%H:%M", row.at) .. " " .. PlayerName.Display(row.sender) .. ": " .. row.text)
  end
end

ns.SilencedLines = SilencedLines
return SilencedLines
