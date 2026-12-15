-- Guild news between Guildy users in the stubbed client (tests/wow.lua): loot lines, legacy challenges and
-- level 60 become entries and go out as NEWS; received ones merge; a summary that knows less gets the list.
-- Roster: Ran Fred (the player), Makira Farron (level 59) and Au Tsch.
local T = ...

local clock = 1000
local now = 1800000000
local sent = {}
local roster = {
  { "Ran-Fred", "Offizier", 1, 60, "Druide", "Sturmwind", "", "", true, 0, "DRUID", nil, nil, false, nil, nil, "Player-1-01" },
  { "Makira-Farron", "Offizier", 1, 59, "Paladin", "Eisenschmiede", "", "", true, 0, "PALADIN", nil, nil, false, nil, nil, "Player-1-02" },
  { "Au-Tsch", "Haifutter", 2, 21, "Schurke", "Dämmerwald", "", "", true, 0, "ROGUE", nil, nil, false, nil, nil, "Player-1-03" },
}

local EPIC = "|cffa335ee|Hitem:19019::::::::60:::::|h[Donnerzorn]|h|r"
local BLUE = "|cff0070dd|Hitem:13340::::::::60:::::|h[Umhang]|h|r"
local MOUNT = "|cff1eff00|Hitem:13335::::::::60:::::|h[Zügel]|h|r"

local function Setup(env)
  env.GetTime = function() return clock end
  env.GetServerTime = function() return now end
  env.C_ChatInfo.SendAddonMessage = function(_, text) sent[#sent + 1] = text end
  env.LOOT_ITEM = "%s bekommt Beute: %s."
  env.LOOT_ITEM_MULTIPLE = "%s erhält Beute: %sx%d."
  env.LOOT_ITEM_SELF = "Ihr erhaltet Beute: %s."
  env.LOOT_ITEM_SELF_MULTIPLE = "Ihr erhaltet Beute: %sx%d."
  env.LOOT_ITEM_PUSHED_SELF = "Ihr bekommt einen Gegenstand: %s."
  env.GetInstanceInfo = function() return "Geschmolzener Kern", "raid", 9, "40 Spieler", 40, 0, false, 409 end
  env.C_MountJournal = { GetMountFromItem = function(id) return id == 13335 and 7 or nil end }
  env.GetAchievementInfo = function(id) return id, "Meister: Druide", 10, true end
  env.C_Timer.NewTicker = function() return { Cancel = function() end } end
end
local world = dofile(T.testsDir .. "/wow.lua")(T, { roster = roster, setup = Setup })
local env, ns, errors = world.env, world.ns, world.errors
local Fire, RunTimers = world.Fire, world.RunTimers
local P = ns.Protocol

local function SendAll()
  for _ = 1, 200 do
    if ns.Sync.Waiting() == 0 then return end
    clock = clock + 20
    ns.Sync.Pump()
  end
end

local function Messages(kind)
  SendAll()
  local assembler, found = P.NewAssembler(), {}
  for _, part in ipairs(sent) do
    local payload = P.AddPart(assembler, "x", part, 0)
    local envelope = payload and P.Decode(payload)
    if envelope and envelope.t == kind then found[#found + 1] = envelope.d end
  end
  sent = {}
  return found
end

local msg = 0
local function Receive(kind, data, sender)
  msg = msg + 1
  for _, part in ipairs(P.Chunk("n" .. msg, P.Encode(kind, data, "1.24.0"))) do
    Fire("CHAT_MSG_ADDON", "GUILDY", part, "GUILD", sender)
  end
end

local function Entries(kind)
  local list = {}
  for _, entry in pairs(ns.GuildData().news or {}) do
    if not kind or entry.k == kind then list[#list + 1] = entry end
  end
  return list
end

local function Clear()
  ns.GuildData().news = {}
end

local function Loot(text, sender)
  Fire("CHAT_MSG_LOOT", text, sender or "", "", "", "", "", 0, 0, "", 0, 0, "Player-1-02")
end

T.describe("Guild news between Guildy users", function()
  Fire("ADDON_LOADED", "Guildy")
  Fire("PLAYER_LOGIN")
  Fire("GUILD_ROSTER_UPDATE")
  RunTimers()
  Messages("NEWS")

  T.it("adds no challenge at login", function()
    T.eq(#Entries("legacy"), 0)
  end)

  T.it("records an epic another member looted and sends one NEWS", function()
    local fired = 0
    ns.On("NEWS", function() fired = fired + 1 end)
    Loot("Makira Farron bekommt Beute: " .. EPIC .. ".", "Makira Farron")
    local list = Entries("loot")
    T.eq(#list, 1)
    T.eq({ list[1].p, list[1].q, list[1].i, list[1].z, list[1].zi }, { "Makira Farron", 4, 19019, "Geschmolzener Kern", 409 })
    T.eq(list[1].w, { "Ran Fred" })
    T.eq(fired, 1)
    local messages = Messages("NEWS")
    T.eq(#messages, 1)
    T.eq(messages[1].e[1].p, "Makira Farron")
    T.eq(errors, {})
  end)

  T.it("ignores rare items, non-members and pushed items", function()
    Clear()
    Loot("Makira Farron bekommt Beute: " .. BLUE .. ".")
    Loot("Fremder Name bekommt Beute: " .. EPIC .. ".")
    Loot("Ihr bekommt einen Gegenstand: " .. EPIC .. ".")
    T.eq(#Entries(), 0)
    T.eq(#Messages("NEWS"), 0)
  end)

  T.it("counts a mount whatever its quality", function()
    Clear()
    Loot("Makira Farron bekommt Beute: " .. MOUNT .. ".")
    local list = Entries("loot")
    T.eq(#list, 1)
    T.eq(list[1].m, true)
    Messages("NEWS")
  end)

  T.it("records own loot without the final period", function()
    Clear()
    Loot("Ihr erhaltet Beute: " .. EPIC)
    local list = Entries("loot")
    T.eq(#list, 1)
    T.eq(list[1].p, "Ran Fred")
    T.eq(#Messages("NEWS"), 1)
  end)

  T.it("keeps own loot and own challenges at home with sharing off", function()
    Clear()
    ns.Settings().share = false
    Loot("Ihr erhaltet Beute: " .. EPIC .. ".")
    Fire("ACHIEVEMENT_EARNED", 61504)
    T.eq(#Entries("loot"), 1)
    T.eq(#Entries("legacy"), 1)
    T.eq(Entries("legacy")[1].w, {})
    T.eq(#Messages("NEWS"), 0)
    Loot("Makira Farron bekommt Beute: " .. EPIC .. ".")
    local messages = Messages("NEWS")
    T.eq(#messages, 1)
    T.eq(messages[1].e[1].p, "Makira Farron")
    T.eq(messages[1].e[1].w, {})
    ns.Settings().share = true
  end)

  T.it("shares an own challenge with sharing on", function()
    Clear()
    Fire("ACHIEVEMENT_EARNED", 61505)
    local list = Entries("legacy")
    T.eq(#list, 1)
    T.eq({ list[1].p, list[1].i }, { "Ran Fred", 61505 })
    T.eq(#Messages("NEWS"), 1)
  end)

  T.it("adds level 60 where the banner comes", function()
    Clear()
    roster[2][4] = 60
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    local list = Entries("level")
    T.eq(#list, 1)
    T.eq({ list[1].p, list[1].i }, { "Makira Farron", 60 })
    T.eq(#Messages("NEWS"), 1)
    Fire("GUILD_ROSTER_UPDATE")
    RunTimers()
    T.eq(#Entries("level"), 1)
    T.eq(#Messages("NEWS"), 0)
  end)

  T.it("takes in received news and merges a second witness", function()
    Clear()
    local fired = 0
    ns.On("NEWS", function() fired = fired + 1 end)
    local item = { k = "loot", p = "Au Tsch", at = now - 60, i = 19019, q = 4, z = "Geschmolzener Kern", w = { "Au Tsch" } }
    Receive("NEWS", { e = { item } }, "Au Tsch")
    T.eq(#Entries(), 1)
    T.truthy(fired >= 1, "fired NEWS")
    local second = { k = "loot", p = "Au Tsch", at = now - 57, i = 19019, q = 4, z = "Geschmolzener Kern",
      w = { "Makira Farron" } }
    Receive("NEWS", { e = { second } }, "Makira Farron")
    T.eq(#Entries(), 1)
    T.eq(Entries()[1].w, { "Au Tsch", "Makira Farron" })
    T.eq(errors, {})
  end)

  T.it("carries a digest in the summary and offers the list once to one who knows less", function()
    Messages("SUM")
    ns.Sync.SendSummary()
    RunTimers()
    local sums = Messages("SUM")
    T.truthy(#sums >= 1, "a summary went out")
    T.eq(sums[1].n.n, #Entries())
    Receive("SUM", { n = { n = 0, m = 0, s = 0 } }, "Au Tsch")
    RunTimers()
    T.eq(#Messages("NEWS"), 1)
    Receive("SUM", { n = { n = 0, m = 0, s = 0 } }, "Au Tsch")
    RunTimers()
    T.eq(#Messages("NEWS"), 0)
  end)

  T.it("shows the feed in Info & Log", function()
    Clear()
    local L = ns.L
    for n, q in ipairs({ 4, 5 }) do
      Receive("NEWS", { e = { { k = "loot", p = "Au Tsch", at = now - 3600 + n * 600, i = 19018 + n, q = q,
        z = "Geschmolzener Kern", w = { "Au Tsch" } } } }, "Au Tsch")
    end
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("info")
    local view = ns.UI.TabView("info")
    T.eq(view.Title:GetText(), L.NEWS_TITLE)
    local rows = view.feedRows
    T.eq(rows[1].row, "day")
    T.eq(rows[2].row, "block")
    T.eq(rows[2].z, "Geschmolzener Kern")
    local before = #rows
    Receive("NEWS", { e = { { k = "level", p = "Au Tsch", at = now - 10, i = 60, w = { "Au Tsch" } } } }, "Au Tsch")
    ns.UI.FlushRefresh()
    T.eq(#view.feedRows, before + 1)
    view:SetFilter("guild")
    for _, row in ipairs(view.feedRows) do T.truthy(row.row == "day" or row.row == "log", "only log rows: " .. row.row) end
    view:SetFilter("all")
    -- an item the client does not know yet: its ID in brackets, no error (Review Focus 2)
    local text = view.RowText({ row = "item", e = { k = "loot", p = "Au Tsch", at = now, i = 19019, q = 4 } })
    T.truthy(text:find("[item:19019]", 1, true), "placeholder for an unknown item: " .. tostring(text))
    -- a place an English client named: in the player's language through its instance ID
    rawset(env, "GetRealZoneText", function(id) return id == 409 and "Geschmolzener Kern" or "" end)
    local block = view.RowText({ row = "block", z = "Molten Core", zi = 409, first = now, last = now, q4 = 1, q5 = 0,
      mounts = 0 })
    T.truthy(block:find("Geschmolzener Kern", 1, true), "German name: " .. block)
    local alone = view.RowText({ row = "entry", zi = 777, e = { k = "loot", p = "Au Tsch", at = now, i = 19019, q = 4,
      z = "Molten Core" } })
    T.truthy(alone:find("Molten Core", 1, true), "the written name when the game knows no other: " .. alone)
    rawset(env, "GetRealZoneText", nil)
    T.eq(errors, {})
  end)

  T.it("fills in the instance ID of older entries in the store, in the player's language too", function()
    Clear()
    Receive("NEWS", { e = { { k = "loot", p = "Au Tsch", at = now - 1200, i = 19019, q = 4, z = "Geschmolzener Kern",
      w = { "Au Tsch" } }, { k = "loot", p = "Au Tsch", at = now - 600, i = 19020, q = 4, z = "Molten Core", zi = 409,
      w = { "Au Tsch" } } } }, "Au Tsch")
    rawset(env, "GetRealZoneText", function(id) return id == 409 and "Geschmolzener Kern" or "" end)
    ns.GameNews.Fresh()
    rawset(env, "GetRealZoneText", nil)
    for _, e in ipairs(Entries("loot")) do T.eq(e.zi, 409) end
    T.eq(errors, {})
  end)

  T.it("finds the ID of an older entry's place among the game's names, in steps, once a session", function()
    Clear()
    Receive("NEWS", { e = { { k = "loot", p = "Au Tsch", at = now - 1200, i = 19019, q = 4, z = "Stratholme",
      w = { "Au Tsch" } }, { k = "loot", p = "Au Tsch", at = now - 600, i = 19020, q = 4, z = "Scholomance",
      w = { "Au Tsch" } } } }, "Au Tsch")
    local names = { [329] = "Stratholme", [289] = "Scholomance", [1007] = "Scholomance" }
    local asked = 0
    rawset(env, "GetRealZoneText", function(id)
      asked = asked + 1
      return names[id] or "Ironforge" -- (what an ID no map has may answer: the zone the player is in)
    end)
    local max, step = ns.GameNews.PLACE_MAX, ns.GameNews.PLACE_STEP
    ns.GameNews.PLACE_MAX, ns.GameNews.PLACE_STEP = 1200, 500
    ns.GameNews.ForgetPlaceNames()
    local fired = 0
    ns.On("NEWS", function() fired = fired + 1 end)
    ns.GameNews.Fresh()
    T.truthy(asked < 1200, "in steps: " .. asked)
    RunTimers()
    RunTimers()
    local byItem = {}
    for _, e in ipairs(Entries("loot")) do byItem[e.i] = e.zi or false end
    T.eq(byItem, { [19019] = 329, [19020] = false }) -- (Scholomance has two IDs: left out)
    T.truthy(fired > 0, "the feed redrawn")
    asked = 0
    ns.GameNews.Fresh()
    RunTimers()
    T.eq(asked <= 1, true, "not read again: " .. asked)
    ns.GameNews.PLACE_MAX, ns.GameNews.PLACE_STEP = max, step
    rawset(env, "GetRealZoneText", nil)
    T.eq(errors, {})
  end)

  T.it("puts a later gear-like message ahead of news not yet on its way", function()
    Clear()
    for n = 1, 200 do
      ns.News.Add(ns.GuildData().news, { k = "loot", p = "Au Tsch", at = now - n * 700, i = 1000 + n, q = 4,
        z = "Geschmolzener Kern", w = { "Au Tsch" } }, now)
    end
    Messages("NEWS")
    ns.Sync.ShareNews()
    ns.GameBlacklist.Add("Krag Eisenzahn", "kos", "campt")
    SendAll()
    local assembler, kinds = P.NewAssembler(), {}
    for _, part in ipairs(sent) do
      local payload = P.AddPart(assembler, "x", part, 0)
      local envelope = payload and P.Decode(payload)
      if envelope then kinds[#kinds + 1] = envelope.t end
    end
    sent = {}
    local bl, lastNews
    for n, kind in ipairs(kinds) do
      if kind == "BL" then bl = n end
      if kind == "NEWS" then lastNews = n end
    end
    T.truthy(bl and lastNews and bl < lastNews, "BL went before the news still waiting: " .. table.concat(kinds, ","))
  end)

  T.it("stops sending its whole store once someone else's news arrived", function()
    Messages("NEWS")
    Receive("SUM", { n = { n = 0, m = 0, s = 1 } }, "Makira Farron")
    local whole = #ns.News.Wire(ns.GuildData().news)
    RunTimers() -- the offer: the whole store goes in line, the first parts out at once
    Receive("NEWS", { e = { { k = "level", p = "Au Tsch", at = now - 5, i = 60, w = { "Au Tsch" } } } }, "Au Tsch")
    local messages = Messages("NEWS")
    T.truthy(#messages >= 1 and #messages < whole, "the rest was left out: " .. #messages)
  end)

  T.it("drops entries older than 30 days before it sums up", function()
    Clear()
    ns.GuildData().news["old"] = { k = "level", p = "Au Tsch", at = now - 31 * 86400, i = 60, w = {} }
    Messages("SUM")
    ns.Sync.SendSummary()
    RunTimers()
    local sums = Messages("SUM")
    T.eq(sums[1].n.n, 0)
    T.eq(ns.GuildData().news["old"], nil)
  end)

  T.it("asks once for an item the game does not have and does not redraw for it", function()
    local asked, fired = 0, 0
    env.C_Item = env.C_Item or {}
    env.C_Item.RequestLoadItemDataByID = function() asked = asked + 1 end
    ns.On("NEWS", function() fired = fired + 1 end)
    T.eq(ns.GameNews.ItemName(9999999), nil)
    Fire("ITEM_DATA_LOAD_RESULT", 9999999, false)
    T.eq(ns.GameNews.ItemName(9999999), nil)
    T.eq({ asked, fired }, { 1, 0 })
  end)

  T.it("redraws only the Info & Log tab for news", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("members")
    local view, calls = ns.UI.TabView("members"), 0
    local refresh = view.Refresh
    view.Refresh = function(...) calls = calls + 1 return refresh(...) end
    ns.Fire("NEWS")
    view.Refresh = refresh
    T.eq(calls, 0)
    ns.UI.SelectTab("info")
  end)

  T.it("reads no guild info in combat: Forever blocks it there", function()
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("info")
    local view = ns.UI.TabView("info")
    local shown = view.Info:GetText()
    local calls = 0
    local get = env.C_GuildInfo.GetInfoText
    env.C_GuildInfo.GetInfoText = function() calls = calls + 1 return "Discord" end
    env.InCombatLockdown = function() return true end
    ns.Fire("NEWS")
    view:Refresh()
    T.eq(calls, 0)
    T.eq(view.Info:GetText(), shown)
    env.InCombatLockdown = function() return false end
    env.C_GuildInfo.GetInfoText = get
    T.eq(errors, {})
  end)

  T.it("filters the guild log by kind under Gilde, as the log did", function()
    local events = { { "invite", "Makira-Farron", "Au-Tsch", nil, 0, 0, 1, 0 },
      { "remove", "Makira-Farron", "Fremder-Name", nil, 0, 0, 0, 5 }, { "join", "Au-Tsch", nil, nil, 0, 0, 0, 2 } }
    env.GetNumGuildEvents = function() return #events end
    env.GetGuildEventInfo = function(i) return unpack(events[i], 1, 8) end
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("info")
    local view = ns.UI.TabView("info")
    view:Refresh()
    T.eq(view.LogKinds:IsShown(), false)
    view:SetFilter("guild")
    T.eq(view.LogKinds:IsShown(), true)
    local function Kinds()
      local list = {}
      for _, row in ipairs(view.feedRows) do if row.row == "log" then list[#list + 1] = row.line.kind end end
      return list
    end
    T.eq(#Kinds(), 3)
    view:SetLogKind("left")
    T.eq(Kinds(), { "remove" })
    view:SetLogKind("invite")
    T.eq(Kinds(), { "invite" })
    view:SetFilter("all")
    T.eq(view.LogKinds:IsShown(), false)
    view:SetLogKind("all")
    T.eq(errors, {})
  end)

  T.it("treats a click on looted items like one on an item link: chat link and dressing room", function()
    Clear()
    local clicked, handled = {}, true
    rawset(env, "HandleModifiedItemClick", function(link) clicked[#clicked + 1] = link return handled end)
    rawset(env, "GetItemInfo", function(id) if id == 19019 then return "Donnerzorn", EPIC end end)
    local function Click(row, button)
      local script = row:GetScript("OnMouseUp") or row:GetScript("OnClick")
      script(row, button or "LeftButton")
    end
    local drop = { k = "loot", p = "Au Tsch", at = now - 3600, i = 19019, q = 4, w = { "Au Tsch" } }
    ns.News.Add(ns.GuildData().news, drop, now)
    -- Info & Log
    env.CommunitiesFrame:Show()
    ns.UI.SelectTab("info")
    local view = ns.UI.TabView("info")
    view:SetFilter("loot")
    view:RefreshLog()
    local found
    for _, row in pairs(view.Log.rows) do
      if row.item and row.item.e and row.item.e.i == 19019 then found = row end
    end
    T.truthy(found, "the drop has a row")
    Click(found)
    T.eq(clicked, { EPIC })
    Click(found, "RightButton")
    T.eq(#clicked, 1)
    -- no item, or one the client does not know yet: nothing happens
    found.item = { row = "day", at = now }
    Click(found)
    found.item = { row = "entry", e = { k = "legacy", p = "Au Tsch", at = now, i = 19019 } }
    Click(found)
    found.item = { row = "entry", e = { k = "loot", p = "Au Tsch", at = now, i = 19020, q = 4 } }
    Click(found)
    T.eq(#clicked, 1)
    view:SetFilter("all")
    -- the Overview's comings and goings
    local box = ns.UI.OverviewChangesBox(ns.CreateFrame("Frame"))
    box:Fill()
    for _, row in pairs(box.List.rows) do if row.link == "item:19019" then Click(row) end end
    T.eq(clicked, { EPIC, EPIC })
    rawset(env, "HandleModifiedItemClick", nil)
    Click(found) -- a client without Blizzard's function: no error
    rawset(env, "GetItemInfo", nil)
    T.eq(errors, {})
  end)

  T.it("mixes loot, challenges and level 60 into the Overview's comings and goings", function()
    Clear()
    local book = ns.GuildData().news
    ns.News.Add(book, { k = "loot", p = "Au Tsch", at = now - 3600, i = 19019, q = 4, w = { "Au Tsch" } }, now)
    ns.News.Add(book, { k = "legacy", p = "Makira Farron", at = now - 2 * 86400, i = 61504, w = {} }, now)
    ns.News.Add(book, { k = "level", p = "Au Tsch", at = now - 40 * 86400 + 1, i = 60, w = {} }, now - 39 * 86400)
    local events = { { "join", "Makira-Farron", nil, nil, 0, 0, 1, 0 } }
    env.GetNumGuildEvents = function() return #events end
    env.GetGuildEventInfo = function(i) return unpack(events[i], 1, 8) end
    local box = ns.UI.OverviewChangesBox(ns.CreateFrame("Frame"))
    box:Fill()
    local kinds = {}
    for n, item in ipairs(box.items) do kinds[n] = item.e and item.e.k or item.kind end
    T.eq(kinds, { "loot", "join", "legacy" })
    T.eq(errors, {})
  end)

  T.it("sends no news to an older Guildy's summary without n", function()
    Receive("SUM", { d = {} }, "Makira Farron")
    RunTimers()
    T.eq(#Messages("NEWS"), 0)
    T.eq(errors, {})
  end)
end)
