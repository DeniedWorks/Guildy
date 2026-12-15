-- The summary after a login in the stubbed client (tests/wow.lua): once, about 20 seconds after the
-- login, when the player was away long enough. In a window by default (UI/Away.lua), as a chat line or not
-- at all (settings.awayMode); /guildy away opens the window, /guildy away test shows the last 48 hours.
local T = ...
local NOW = 1700000000 -- GetServerTime in tests/wow.lua

local function World(settings, events, items)
  local lines = {}
  local w = dofile(T.testsDir .. "/wow.lua")(T, {
    items = items,
    setup = function(env)
      settings.language = "enUS"
      env.GuildyDB = { settings = settings }
      if events then
        env.GetNumGuildEvents = function() return #events end
        env.GetGuildEventInfo = function(i) return unpack(events[i], 1, 8) end
      end
    end })
  rawset(w.env.DEFAULT_CHAT_FRAME, "AddMessage", function(_, text) lines[#lines + 1] = text end)
  w.Fire("ADDON_LOADED", "Guildy")
  w.Fire("PLAYER_LOGIN")
  w.Fire("GUILD_ROSTER_UPDATE")
  w.RunTimers()
  w.lines = lines
  return w
end

local function Said(w, text)
  for _, line in ipairs(w.lines) do
    if line:find(text, 1, true) then return line end
  end
  return nil
end

local function Window(w)
  local win = w.ns.UI.AwayWindow()
  return win and win:IsShown() and win or nil
end

-- the game's event log, newest last: kind, player1, player2, rank, years, months, days, hours
local EVENTS = {
  { "join", "Au-Tsch", nil, nil, 0, 0, 1, 0 },
  { "promote", "Ran-Fred", "Makira-Farron", "Veteran", 0, 0, 0, 5 },
  { "remove", "Ran-Fred", "Xii-Lightspark", nil, 0, 0, 0, 3 },
  { "quit", "Bodo-Brummbart", nil, nil, 0, 0, 0, 2 },
  { "join", "Alt-Zeit", nil, nil, 0, 0, 3, 0 }, -- before the last visit
}

T.describe("Summary after a login", function()
  T.it("opens the window once with who came, went and changed rank since the last logout", function()
    local w = World({ lastLogout = NOW - 2 * 86400 }, EVENTS)
    local win = Window(w)
    T.truthy(win, "the window is shown")
    T.eq(win.Tiles.joined.Value:GetText(), "1")
    T.eq(win.Tiles.left.Value:GetText(), "2")
    T.eq(win.Tiles.promoted.Value:GetText(), "1")
    T.truthy(win.Tiles.left.Line:GetText():find(w.ns.L.AWAY_LINE_REMOVED:format(1), 1, true), win.Tiles.left.Line:GetText())
    local names = {}
    for _, row in ipairs(win.People.Rows) do
      if row:IsShown() then names[#names + 1] = row.member end
    end
    T.eq(names, { "Au Tsch", "Bodo Brummbart", "Xii Lightspark", "Makira Farron" })
    T.eq(win.ShowCheck:GetChecked(), true)
    T.eq(w.ns.Settings().awaySaid, w.ns.Chat.SeenMark())
    win:Hide()
    w.ns.GameAway.Report()
    T.eq(Window(w), nil, "not twice for the same logout")
    T.eq(w.errors, {})
  end)

  T.it("opens a member's page from a name, with the next J when the guild window is closed", function()
    local w = World({ lastLogout = NOW - 2 * 86400 }, EVENTS)
    local win = Window(w)
    local row = win.People.Rows[1]
    row:GetScript("OnClick")(row)
    T.truthy(Said(w, "Au Tsch"), table.concat(w.lines, " | "))
    w.env.CommunitiesFrame:Show()
    local page = w.ns.UI.MemberPage()
    T.truthy(page and page:IsShown() and page.member.name == "Au Tsch", "Guildy opens on the page")
    T.eq(w.errors, {})
  end)

  T.it("takes a Shift or Ctrl click on a looted item as one on its link, any other opens the member", function()
    local w = World({ lastLogout = NOW - 2 * 86400 }, EVENTS)
    local link, key, clicked = "|cffa335ee|Hitem:19019::::::::60:::::|h[Donnerzorn]|h|r", nil, {}
    rawset(w.env, "GetItemInfo", function() return "Donnerzorn", link end)
    rawset(w.env, "IsModifiedClick", function(action) return action == key end)
    rawset(w.env, "HandleModifiedItemClick", function(text) clicked[#clicked + 1] = text return false end)
    local row = Window(w).Deeds.Rows[1] or Window(w).People.Rows[1]
    row:Set({ name = "Au Tsch", link = "item:19019", at = NOW })
    for _, action in ipairs({ "CHATLINK", "DRESSUP" }) do
      key = action
      row:GetScript("OnClick")(row, "LeftButton")
    end
    T.eq(clicked, { link, link })
    T.eq(Said(w, "Au Tsch"), nil, "no member page for these")
    key = nil
    row:GetScript("OnClick")(row, "LeftButton")
    T.eq(#clicked, 2)
    T.truthy(Said(w, "Au Tsch"), "a plain click opens the member")
    T.eq(w.errors, {})
  end)

  T.it("says it in one chat line instead, or nothing, as the option says", function()
    local w = World({ lastLogout = NOW - 2 * 86400, awayMode = "chat" }, EVENTS)
    T.eq(Window(w), nil)
    local line = Said(w, w.ns.L.AWAY_SUMMARY:match("^[^%(]*"))
    T.truthy(line and line:find(w.ns.L.AWAY_JOINED:format(1), 1, true), tostring(line))
    T.eq(Window(World({ lastLogout = NOW - 2 * 86400, awayMode = "off" }, EVENTS)), nil)
    T.eq(Window(World({ lastLogout = NOW - 2 * 86400, awaySummary = false }, EVENTS)), nil, "the old switch")
  end)

  T.it("says nothing after a short break, without a known logout, or when nothing happened", function()
    T.eq(Window(World({ lastLogout = NOW - 60 }, EVENTS)), nil)
    T.eq(Window(World({}, EVENTS)), nil)
    T.eq(Window(World({ lastLogout = NOW - 2 * 86400 }, {})), nil)
  end)

  T.it("opens on /guildy away, also when nothing happened", function()
    local w = World({ lastLogout = NOW - 3600 }, {})
    w.env.SlashCmdList.GUILDY("away")
    local win = Window(w)
    T.truthy(win, "the window")
    T.truthy(win.People.Empty:IsShown() and win.Deeds.Empty:IsShown(), "both lists say nothing happened")
    local fresh = World({}, {})
    fresh.env.SlashCmdList.GUILDY("away")
    T.truthy(Said(fresh, fresh.ns.L.AWAY_UNKNOWN), table.concat(fresh.lines, " | "))
  end)

  T.it("shows the last 48 hours on /guildy away test, whenever the last visit was", function()
    local w = World({ lastLogout = NOW - 60 }, EVENTS)
    w.env.SlashCmdList.GUILDY("away test")
    local win = Window(w)
    T.truthy(win, "the window")
    T.eq(win.Tiles.joined.Value:GetText(), "1", "the join a day ago counts, the one three days ago not")
    T.eq(win.Test:GetText(), w.ns.L.AWAY_TEST_NOTE)
    T.eq(w.ns.Settings().awaySaid, nil, "a test is no visit")
    T.eq(w.errors, {})
  end)

  T.it("the window's box switches to the chat line; Info & Log opens with the next J", function()
    local w = World({ lastLogout = NOW - 2 * 86400 }, EVENTS)
    local win = Window(w)
    win.ShowCheck:SetChecked(false)
    win.ShowCheck:GetScript("OnClick")(win.ShowCheck)
    T.eq(w.ns.Settings().awayMode, "chat")
    win.Log:GetScript("OnClick")(win.Log)
    T.eq(win:IsShown(), false)
    T.truthy(Said(w, w.ns.L.AWAY_PRESS_J_LOG), table.concat(w.lines, " | "))
    w.env.CommunitiesFrame:Show()
    T.eq(w.ns.UI.Current(), "info")
    T.eq(w.errors, {})
  end)

  T.it("marks the end of what is new in the Info & Log tab", function()
    local w = World({ lastLogout = NOW - 2 * 86400 }, EVENTS)
    w.env.CommunitiesFrame:Show()
    w.ns.UI.SelectTab("info")
    local view = w.ns.UI.TabView("info")
    view:Refresh()
    local kinds = {}
    for _, row in ipairs(view.feedRows) do kinds[#kinds + 1] = row.row end
    T.truthy(table.concat(kinds, " "):find("since", 1, true), table.concat(kinds, " "))
    T.eq(w.errors, {})
  end)
  T.it("shows as many as fit and says how many more are in Info & Log", function()
    local many = {}
    for n = 1, 30 do many[n] = { "join", "Neu-" .. n, nil, nil, 0, 0, 0, n } end
    local w = World({ lastLogout = NOW - 2 * 86400 }, many)
    local win = Window(w)
    local shown = 0
    for _, row in ipairs(win.People.Rows) do if row:IsShown() then shown = shown + 1 end end
    T.truthy(shown > 3 and shown < 30, tostring(shown))
    T.eq(win.People.More:GetText(), w.ns.L.AWAY_MORE:format(30 - shown))
    T.eq(w.errors, {})
  end)
  -- in game 2026-12-05: an epic drop showed as [item:252895], its name was not in the client yet
  T.it("shows an item's name once the client has it", function()
    local w = World({ lastLogout = NOW - 60 }, {}, { [19019] = { name = "Donnerzorn", level = 70 } })
    w.ns.News.Add(w.ns.GuildData().news, { k = "loot", p = "Au Tsch", at = NOW - 3600, i = 19019, q = 5,
      w = { "Au Tsch" } }, NOW)
    w.env.SlashCmdList.GUILDY("away test")
    local win = Window(w)
    local row = win.Deeds.Rows[1]
    T.truthy(row.What:GetText():find("item:19019", 1, true), row.What:GetText())
    w.RunTimers() -- the client's answer, then Game/News.lua fires NEWS
    T.truthy(row.What:GetText():find("Donnerzorn", 1, true), row.What:GetText())
    T.eq(w.errors, {})
  end)
end)
